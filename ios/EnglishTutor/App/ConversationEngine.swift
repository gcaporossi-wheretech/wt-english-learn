import AVFoundation
import Foundation
import Observation
import SwiftData

/// Il cuore dell'app, condiviso da iPhone e CarPlay: ascolto a mani libere, risposta in streaming,
/// voce frase per frase, barge-in, salvataggio in SwiftData. Gestisce anche l'esercizio a voce
/// (`/api/exercise`) e, alla chiusura, lancia l'analisi della sessione.
@MainActor
@Observable
final class ConversationEngine {
    static let shared = ConversationEngine()

    enum State: Equatable { case idle, starting, listening, thinking, speaking, paused, error(String) }

    /// Fine pilotata dal tutor: riepilogo parlato ("Let's wrap up") o chiusura dell'esercizio.
    enum WrapUpState: Equatable { case none, speaking, finished }

    private(set) var state: State = .idle
    /// Tipo dell'ultimo errore, per scegliere testo e azione (Riprova, Apri impostazioni, ...). nil se non in errore.
    private(set) var errorKind: ProxyError.Kind?
    private(set) var partialText = ""
    private(set) var lastPronunciation: PronunciationSummary?
    private(set) var session: TutorSession?
    private(set) var latenciesMs: [Int] = []
    /// Livello reale del microfono 0-1, aggiornato una decina di volte al secondo. Senza cancello (cuffie,
    /// sensibilità alta, ripiego) è approssimato dall'attività di riconoscimento: pulsa mentre parli.
    private(set) var inputLevel: Double = 0
    /// Cancello del microfono aperto (sta passando voce). Senza cancello vale sempre true: tutto passa.
    private(set) var isGateOpen = true
    private(set) var wrapUpState: WrapUpState = .none
    /// Ultima sessione chiusa (per aprire il riepilogo): impostata da `stop()`.
    private(set) var lastEndedSession: TutorSession?
    /// Esercizio in corso (nil in conversazione).
    private(set) var currentExercise: ExerciseProposal?
    /// True quando il tutor ha chiuso l'esercizio e la riproduzione è finita (il motore è tornato `idle`).
    private(set) var exerciseFinished = false

    private let recognizer = SpeechRecognizerService()
    private let player = SpeechPlayer()
    private var topic: ProxyClient.Topic?
    private var exerciseSpec: ExerciseSpec?
    private var weakPointStrings: [String] = []
    private var levelProfile: LevelProfile?
    private var exerciseEndReceived = false
    private var replyTask: Task<Void, Never>?
    private var tokenTask: Task<Void, Never>?
    private var levelTask: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    private var context: ModelContext { DataStore.shared.container.mainContext }

    private init() {
        recognizer.onPartial = { [weak self] text in
            guard let self else { return }
            // Mentre il tutor parla un parziale non ancora accettato come barge-in è rumore o eco: si scarta.
            if state == .speaking { return }
            partialText = text
            if state == .listening, recognizer.liveInput == nil { inputLevel = 1 }
        }
        recognizer.onSpeechStarted = { [weak self] text in self?.userStartedSpeaking(partial: text) }
        recognizer.onFatal = { [weak self] error in
            guard let self else { return }
            stop()
            setError(ProxyError.from(error))
        }
        recognizer.onTurn = { [weak self] turn in self?.userFinished(turn) }
        // Telefonata, Siri: pausa automatica. Non riparte da sola.
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in if began { self?.pause() } }
        }
    }

    var isActive: Bool { state != .idle && !isError }
    private var isError: Bool { if case .error = state { true } else { false } }

    // MARK: - Avvio

    /// Chiacchierata libera (argomento proposto a voce) o su un tema di attualità / un argomento scritto.
    func start(topic: ProxyClient.Topic? = nil) async {
        let mode = topic == nil ? "free" : "news"
        await begin(mode: mode, topic: topic, exercise: nil) {
            guard let topic else { return nil }
            // Il tutor apre lui la conversazione sul tema scelto.
            return topic.isOwn ? "Let's talk about \(topic.title)" : "Let's talk about this: \(topic.title)"
        }
    }

    /// Argomento scritto dall'utente (`TopicPickerView`).
    func startOwnTopic(_ title: String) async {
        await start(topic: .own(title))
    }

    /// Avvio secondo l'impostazione `defaultTopicMode`: a voce, oppure il primo tema di attualità.
    func startDefault() async {
        if AppSettings.defaultTopicMode == "news" {
            let first = try? await fetchTopics().first
            await start(topic: first)
        } else {
            await start()
        }
    }

    /// Esercizio a voce su un punto debole (da `WeakPointRegistry.recommendedExercise` o `exercise(forKey:)`).
    func startExercise(_ proposal: ExerciseProposal) async {
        let record = ExerciseRecord(weakPointKey: proposal.weakPointKey, exerciseType: proposal.exerciseType,
                                    stage: proposal.stage, items: proposal.items)
        await begin(mode: "exercise", topic: nil, exercise: (proposal, record)) { "I'm ready, let's start." }
    }

    /// Esercizio consigliato; in CarPlay stage `controlled` e 5 giri. Errore "nessun punto debole" se non c'è.
    func startRecommendedExercise(carPlay: Bool = false) async {
        guard let proposal = WeakPointRegistry.shared.recommendedExercise(carPlay: carPlay) else {
            setError(.server("Nessun esercizio per ora: servono prima un test o qualche sessione."))
            return
        }
        await startExercise(proposal)
    }

    private func begin(mode: String, topic: ProxyClient.Topic?, exercise: (ExerciseProposal, ExerciseRecord)?,
                       firstText: () -> String?) async {
        guard ProxyClient.current != nil else { setError(ProxyError.tokenMissing); return }
        AssessmentEngine.shared.cancelForOtherActivity()
        stop()
        errorKind = nil
        wrapUpState = .none
        exerciseFinished = false
        exerciseEndReceived = false
        state = .starting
        do {
            guard let client = ProxyClient.current else { throw ProxyError.tokenMissing }
            if UITestOptions.diagnostics {
                // Solo prove in CI: senza microfono o con l'SDK Azure in errore si prosegue lo stesso.
                await prepareInputTolerant(client: client)
            } else {
                guard await AudioSessionManager.requestMicrophone() else { throw ProxyError.microphoneDenied }
                try AudioSessionManager.activate()
                let token = try await client.speechToken()
                try recognizer.start(token: token.token, region: token.region)
                scheduleTokenRefresh(client)
                startLevelDecay()
            }

            self.topic = topic
            exerciseSpec = exercise?.0.spec
            currentExercise = exercise?.0
            // Contesto fissato a inizio sessione e mandato identico a ogni turno (prompt caching).
            weakPointStrings = mode == "exercise" ? [] : WeakPointRegistry.shared.weakPointStrings()
            levelProfile = TutorContext.levelProfile()
            // Velocità del primo turno: dal profilo del test, oppure quella scelta in Impostazioni.
            // Dal secondo turno decide il tutor con il tag <speed>.
            var firstSpeed: SpeechSpeed? = nil
            if let lp = levelProfile { firstSpeed = SpeechSpeed(rawValue: lp.startSpeed) }
            if let chosen = AppSettings.initialVoiceSpeed { firstSpeed = chosen }
            if let firstSpeed { player.speed = firstSpeed }

            let newSession = TutorSession(mode: mode, topicTitle: topic?.title ?? exercise?.0.categoryTitleIt)
            if let record = exercise?.1 { newSession.exerciseJSON = try? JSONEncoder().encode(record) }
            context.insert(newSession)
            session = newSession
            lastPronunciation = nil
            if let text = firstText() {
                send(text: text, pronunciation: nil)
            } else {
                state = .listening
            }
        } catch {
            stop()
            setError(ProxyError.from(error))
        }
    }

    /// Solo con gli argomenti `-uiTestAuto...`: come l'avvio normale, ma ogni passo che fallisce viene
    /// registrato (`UITEST ...`) e saltato, così la sessione parte e il turno testuale può essere inviato.
    private func prepareInputTolerant(client: ProxyClient) async {
        let granted: Bool = await AudioSessionManager.requestMicrophone()
        UITestOptions.log("microfono permesso=" + (granted ? "si" : "no"))
        do {
            try AudioSessionManager.activate()
            UITestOptions.log("sessione audio attivata")
        } catch {
            UITestOptions.log("sessione audio ERRORE: " + String(describing: error))
        }
        do {
            let token: ProxyClient.SpeechToken = try await client.speechToken()
            UITestOptions.log("token Azure ricevuto, regione=" + token.region)
            try recognizer.start(token: token.token, region: token.region)
            UITestOptions.log("riconoscimento Azure avviato")
        } catch {
            UITestOptions.log("riconoscimento ERRORE: " + String(describing: error))
        }
        scheduleTokenRefresh(client)
        startLevelDecay()
    }

    private func setError(_ error: ProxyError) {
        UITestOptions.log("errore mostrato: " + error.localizedDescription)
        errorKind = error.kind
        state = .error(error.localizedDescription)
    }

    // MARK: - Fine, pausa, ripresa

    /// Chiude la sessione: salva, imposta `endedAt` e lancia l'analisi in background (vedi `AnalysisService`).
    func stop() {
        replyTask?.cancel()
        tokenTask?.cancel()
        levelTask?.cancel()
        player.stop()
        recognizer.stop()
        AudioSessionManager.deactivate()
        finalizeSession()
        partialText = ""
        inputLevel = 0
        isGateOpen = true
        state = .idle
    }

    /// "Esci senza salvare": chiude e cancella la sessione corrente, senza analisi.
    func discardAndStop() {
        replyTask?.cancel()
        tokenTask?.cancel()
        levelTask?.cancel()
        player.stop()
        recognizer.stop()
        AudioSessionManager.deactivate()
        if let session, session.endedAt == nil {
            context.delete(session)
            self.session = nil
            try? context.save()
        }
        partialText = ""
        inputLevel = 0
        isGateOpen = true
        state = .idle
    }

    private func finalizeSession() {
        guard let session, session.endedAt == nil else { try? context.save(); return }
        if session.turns.isEmpty {
            context.delete(session)
            self.session = nil
            try? context.save()
            return
        }
        session.endedAt = Date()
        session.analysisStatus = "pending"
        try? context.save()
        lastEndedSession = session
        Task { await AnalysisService.shared.analyze(session) }
    }

    /// Chiude con il riepilogo parlato del tutor. Quando ha finito di parlare il motore chiude da solo la
    /// sessione e `wrapUpState` diventa `.finished`: a quel punto la UI apre `SessionSummaryView`.
    func wrapUp() {
        guard isActive, state != .paused else { return }
        wrapUpState = .speaking
        send(text: "Let's wrap up for today.", pronunciation: nil)
    }

    /// Invia un turno dell'utente scritto, senza microfono (es. "Salta" nell'esercizio). Valido solo in ascolto
    /// o mentre parla il tutor: in quel caso la voce si ferma, la risposta in corso viene chiusa (la parte già
    /// detta resta nel trascritto) e l'ascolto in corso viene scartato. Negli altri stati non fa nulla.
    func sendUserText(_ text: String) async {
        let clean: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, session != nil else { return }
        guard state == .listening || state == .speaking else { return }
        if state == .speaking {
            player.stop()
            replyTask?.cancel()
            state = .listening
            // Aspetta che la risposta interrotta abbia salvato la parte detta, così l'ordine dei turni resta giusto.
            await replyTask?.value
        }
        guard state == .listening, session != nil else { return }
        send(text: clean, pronunciation: nil)
    }

    /// Pausa: ferma voce e riconoscimento, la sessione resta aperta.
    func pause() {
        guard state == .listening || state == .thinking || state == .speaking else { return }
        replyTask?.cancel()
        player.stop()
        recognizer.stop()
        partialText = ""
        inputLevel = 0
        isGateOpen = true
        state = .paused
    }

    /// Riprende dopo la pausa. Se l'ultimo turno è dell'utente e il tutor non ha risposto, chiede la risposta.
    func resume() async {
        guard state == .paused, let client = ProxyClient.current else { return }
        do {
            guard await AudioSessionManager.requestMicrophone() else { throw ProxyError.microphoneDenied }
            try AudioSessionManager.activate()
            let token = try await client.speechToken()
            try recognizer.start(token: token.token, region: token.region)
            scheduleTokenRefresh(client)
            startLevelDecay()
            if session?.orderedTurns.last?.role == "user" {
                state = .thinking
                requestReply()
            } else {
                state = .listening
            }
        } catch {
            setError(ProxyError.from(error))
        }
    }

    /// Dopo un errore di rete o del tutor: richiede la risposta all'ultimo turno dell'utente.
    func retry() {
        guard isError, session?.orderedTurns.last?.role == "user" else { return }
        errorKind = nil
        state = .thinking
        requestReply()
    }

    // MARK: - Turni

    private func userStartedSpeaking(partial: String) {
        // Barge-in: se parli mentre il tutor parla, il tutor si ferma e ti ascolta.
        guard state == .speaking else { return }
        // Con l'altoparlante del telefono un rumore o l'eco residua non devono zittire il tutor: servono
        // almeno due parole e, se c'è il cancello, il cancello aperto senza interruzioni per ~400 ms.
        // Con le cuffie resta com'è: basta qualunque parziale.
        if AudioSessionManager.currentRouteKind() == .builtInSpeaker {
            let words: Int = partial.split(whereSeparator: { $0.isWhitespace }).count
            guard words >= MicGateTuning.bargeInMinWords else { return }
            if let live = recognizer.liveInput {
                guard live.isOpen, live.openSeconds >= MicGateTuning.bargeInMinOpenSeconds else { return }
            }
        }
        player.stop()
        replyTask?.cancel()
        state = .listening
    }

    private func userFinished(_ turn: SpeechRecognizerService.Turn) {
        guard state == .listening else { return }
        lastPronunciation = turn.pronunciation
        send(text: turn.text, pronunciation: turn.pronunciation)
    }

    private func send(text: String, pronunciation: PronunciationSummary?) {
        guard let session else { return }
        session.turns.append(Turn(index: session.turns.count, role: "user", content: text, pronunciation: pronunciation))
        partialText = ""
        state = .thinking
        recognizer.reset()
        requestReply()
    }

    private func requestReply() {
        guard let client = ProxyClient.current, let session else { return }
        let history = ProxyClient.prepareHistory(session.orderedTurns.map {
            ProxyClient.ChatTurn(role: $0.role, content: $0.content, pronunciation: $0.pronunciation)
        })
        let started = ContinuousClock.now
        player.begin()
        player.onFirstAudio = { [weak self] in
            guard let self else { return }
            let ms = (ContinuousClock.now - started).components
            latenciesMs.append(Int(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000))
            UITestOptions.log("voce partita, latenza=" + String(latenciesMs.last ?? 0) + " ms")
            state = .speaking
        }
        player.onFinished = { [weak self] in
            guard let self, state == .speaking || state == .thinking else { return }
            if wrapUpState == .speaking {
                wrapUpState = .finished
                stop()
            } else if exerciseEndReceived {
                exerciseFinished = true
                stop()
            } else {
                recognizer.reset()
                state = .listening
            }
        }

        let stream: AsyncThrowingStream<ChatEvent, Error>
        if let spec = exerciseSpec {
            stream = client.exercise(messages: history, exercise: spec, levelProfile: levelProfile)
        } else {
            stream = client.chat(messages: history, weakPoints: weakPointStrings, topic: topic, levelProfile: levelProfile)
        }

        replyTask = Task {
            var reply = ""
            var splitter = SentenceSplitter()
            var failure: Error?
            do {
                for try await event in stream {
                    switch event {
                    case .speed(let speed):
                        player.speed = speed
                    case .text(let chunk):
                        reply += chunk
                        for sentence in splitter.push(chunk) { player.enqueue(sentence, client: client) }
                    case .end:
                        exerciseEndReceived = true
                    }
                }
            } catch {
                failure = error
            }
            // Interrotto dal barge-in o dalla pausa: non si accoda altro audio, si tiene la parte già detta.
            if !Task.isCancelled {
                if let rest = splitter.flush() { player.enqueue(rest, client: client) }
            }
            if !reply.isEmpty {
                session.turns.append(Turn(index: session.turns.count, role: "assistant", content: reply))
                try? context.save()
            }
            if Task.isCancelled { return }
            if let failure, reply.isEmpty {
                player.stop()
                setError(ProxyError.from(failure))
                return
            }
            player.endOfStream()
        }
    }

    private func scheduleTokenRefresh(_ client: ProxyClient) {
        tokenTask?.cancel()
        tokenTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(9 * 60))
                guard !Task.isCancelled, let token = try? await client.speechToken() else { continue }
                self?.recognizer.updateToken(token.token)
            }
        }
    }

    private func startLevelDecay() {
        levelTask?.cancel()
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                guard let self else { return }
                recognizer.setTutorSpeaking(state == .speaking)
                if let live = recognizer.liveInput {
                    // Livello reale dal cancello: sale subito, scende con un po' di inerzia.
                    inputLevel = live.level > inputLevel ? live.level : inputLevel * 0.6 + live.level * 0.4
                    isGateOpen = live.isOpen
                } else {
                    isGateOpen = true
                    if inputLevel > 0 { inputLevel = max(0, inputLevel - 0.12) }
                }
            }
        }
    }

    // MARK: - Attualità

    func fetchTopics() async throws -> [ProxyClient.Topic] {
        guard let client = ProxyClient.current else { throw ProxyError.tokenMissing }
        return try await client.topics()
    }
}
