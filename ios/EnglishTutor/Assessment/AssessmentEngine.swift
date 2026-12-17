import Foundation
import Observation
import SwiftData

/// Errori propri del test (gli altri sono `ProxyError`).
enum AssessmentError: LocalizedError {
    case noForms
    case noSpeech(section: Int)

    var errorDescription: String? {
        switch self {
        case .noForms: "Non ci sono forme del test disponibili sul server."
        case .noSpeech(let section): "Non ho sentito la tua voce nella sezione \(section). Controlla il microfono e riprova."
        }
    }
}

/// Guida le 4 sezioni del test di livello (docs/test-di-livello.md), salva dopo ogni sezione e al termine
/// invia tutto a `/api/assess`. Usare con `AssessmentEngine.shared`; la procedura è descritta in ARCHITETTURA.md.
@MainActor
@Observable
final class AssessmentEngine {
    static let shared = AssessmentEngine()

    enum Phase: Equatable {
        case idle
        case preparing                  // scarico della forma, creazione o ripresa del record
        case intro(section: Int)        // schermata di istruzione: `beginSection()` la avvia
        case running                    // una sezione in corso
        case sectionError(String)       // rete persa, microfono, ...: `retrySection()` o `exit(save:)`
        case computing                  // "Sto preparando il tuo profilo…"
        case profileFailed(String)      // risposte salvate: `retryProfile()`
        case failed(String)             // errore in preparazione (token, rete, nessuna forma)
        case completed                  // `completedResult` è pronto
    }

    enum StepKind: String, Sendable { case none, reading, speakingPrep, speaking, listening, question, openQuestion, grammar }
    enum Activity: Equatable { case idle, playing, listening, processing }

    struct SectionInfo: Identifiable, Sendable {
        let number: Int
        let title: String
        let minutes: Int
        var id: Int { number }
    }

    static let sections: [SectionInfo] = [
        .init(number: 1, title: "Lettura ad alta voce", minutes: 4),
        .init(number: 2, title: "Parlato spontaneo", minutes: 8),
        .init(number: 3, title: "Ascolto", minutes: 7),
        .init(number: 4, title: "Grammatica e lessico", minutes: 4),
    ]

    private(set) var phase: Phase = .idle
    private(set) var errorKind: ProxyError.Kind?
    private(set) var section = 1
    private(set) var stepIndex = 0              // 0-based nella sezione (nel brano per l'ascolto)
    private(set) var stepCount = 0
    private(set) var stepKind: StepKind = .none
    private(set) var stepTitle = ""             // es. "Frase 3 di 7"
    private(set) var promptText = ""            // testo da mostrare (frase, consegna, domanda)
    private(set) var instructionText = ""
    private(set) var outline: [String] = []         // traccia del parlato ("You can talk about")
    private(set) var options: [AssessmentForm.Option] = []
    private(set) var activity: Activity = .idle
    private(set) var partialText = ""
    private(set) var secondsRemaining: Int?
    private(set) var canReread = false
    private(set) var canReplay = false              // "Riascolta" il brano (una volta)
    private(set) var canContinue = false            // "Vai alle domande" dopo il primo ascolto
    private(set) var canSkip = false
    private(set) var canFinish = false
    private(set) var notices: [String] = []
    private(set) var result: AssessmentResult?
    private(set) var completedResult: AssessmentResult?
    private(set) var form: AssessmentForm?
    /// Id dell'item mostrato (frase, compito, brano, domanda). Letto solo dalla diagnostica `UITEST`.
    private(set) var currentItemId = ""
    /// Solo prove in CI (`-uiTestAutoAssessment`): stato dell'audio del brano e uso del riascolto.
    private(set) var uiTestAudioNote = ""
    private(set) var uiTestReplayUsed = false

    @ObservationIgnored private let capture = UtteranceCapture()
    @ObservationIgnored private let player = SpeechPlayer()
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var tickerTask: Task<Void, Never>?
    @ObservationIgnored private var draft = AssessRequest(formId: "", kind: "baseline")
    @ObservationIgnored private var cachedToken: ProxyClient.SpeechToken?
    @ObservationIgnored private var cachedTokenAt = Date.distantPast
    @ObservationIgnored private var rereadRequested = false
    @ObservationIgnored private var rereadUsed = false
    @ObservationIgnored private var skipRequested = false
    @ObservationIgnored private var choiceContinuation: CheckedContinuation<String?, Never>?
    @ObservationIgnored private var decisionContinuation: CheckedContinuation<Bool, Never>?
    private var context: ModelContext { DataStore.shared.container.mainContext }

    private init() {
        capture.onPartial = { [weak self] text in self?.partialText = text }
    }

    /// Test lasciato a metà (il più recente), se c'è.
    var inProgressResult: AssessmentResult? {
        ((try? context.fetch(FetchDescriptor<AssessmentResult>())) ?? [])
            .filter { $0.status == "inProgress" }
            .max { $0.startedAt < $1.startedAt }
    }

    // MARK: - Preparazione

    /// Riprende il test in corso o ne crea uno nuovo (forma scelta da `AssessmentAnalytics.nextPlan`).
    /// `restart = true` scarta il test in corso. Alla fine la fase è `.intro(section:)` (o `.failed`).
    func prepare(restart: Bool = false) async {
        guard let client = ProxyClient.current else { fail(ProxyError.tokenMissing); return }
        ConversationEngine.shared.stop()
        cancelRun()
        phase = .preparing
        errorKind = nil
        notices = []
        completedResult = nil
        do {
            var existing = inProgressResult
            if restart, let e = existing {
                WeakPointRegistry.shared.deleteAssessment(e)
                existing = nil
            }
            // Se la forma è stata aggiornata sul server dopo l'inizio del test, le risposte salvate non corrispondono
            // più ai contenuti: il test in corso si scarta (non era completato, nessun risultato va perso).
            if let e = existing,
               let serverVersion = (try? await client.assessmentForms())?.forms.first(where: { $0.formId == e.formId })?.version,
               serverVersion != e.formVersion {
                WeakPointRegistry.shared.deleteAssessment(e)
                existing = nil
            }
            let record: AssessmentResult
            if let e = existing {
                record = e
                let f = try await loadForm(id: e.formId, version: e.formVersion, client: client)
                e.formVersion = f.version
                form = f
                draft = e.requestJSON.flatMap { try? JSONDecoder().decode(AssessRequest.self, from: $0) }
                    ?? AssessRequest(formId: e.formId, kind: e.kind)
            } else {
                let list = try await client.assessmentForms()
                let completed = AssessmentAnalytics.completedResults(in: context)
                let history = completed.map { (r: AssessmentResult) -> AssessmentAnalytics.HistoryEntry in
                    AssessmentAnalytics.HistoryEntry(formId: r.formId, takenAt: r.takenAt, isCompleted: true,
                                                     isCurrent: AssessmentAnalytics.isCurrent(r))
                }
                guard let plan = AssessmentAnalytics.nextPlan(history: history, forms: list.forms) else { throw AssessmentError.noForms }
                let version = list.forms.first { $0.formId == plan.formId }?.version
                let f = try await loadForm(id: plan.formId, version: version, client: client)
                record = AssessmentResult(kind: plan.kind, formId: f.formId, formVersion: f.version)
                context.insert(record)
                try? context.save()
                form = f
                draft = AssessRequest(formId: f.formId, kind: plan.kind)
            }
            result = record
            if record.nextSection >= 5 {
                await finalize()
            } else {
                section = record.nextSection
                phase = .intro(section: record.nextSection)
            }
        } catch {
            fail(error)
        }
    }

    private func loadForm(id: String, version: Int?, client: ProxyClient) async throws -> AssessmentForm {
        if let version, let cached = FormCache.load(id: id, version: version) { return cached }
        do {
            let data = try await client.assessmentFormData(id)
            let decoded = try JSONDecoder().decode(AssessmentForm.self, from: data)
            FormCache.save(data, id: id, version: decoded.version)
            return decoded
        } catch {
            if let cached = FormCache.loadLatest(id: id) { return cached }
            throw error
        }
    }

    private func fail(_ error: Error) {
        let message: String
        if let e = error as? AssessmentError {
            message = e.localizedDescription
            errorKind = nil
        } else {
            let e = ProxyError.from(error)
            message = e.localizedDescription
            errorKind = e.kind
        }
        phase = .failed(message)
    }

    // MARK: - Comandi della UI

    /// Dalla schermata di istruzione: avvia la sezione.
    func beginSection() {
        guard case .intro(let n) = phase else { return }
        startRun(n)
    }

    /// Dopo `.sectionError`: la sezione riparte da capo.
    func retrySection() {
        guard case .sectionError = phase, let r = result else { return }
        startRun(r.nextSection)
    }

    /// "Rileggi" (una volta per frase, solo in lettura).
    func reread() {
        guard canReread, stepKind == .reading else { return }
        rereadUsed = true
        rereadRequested = true
        canReread = false
        capture.cancel()
    }

    /// "Ho finito" nel parlato spontaneo.
    func finishSpeaking() {
        guard canFinish else { return }
        capture.finishSoon()
    }

    /// "Riascolta" il brano d'ascolto (una volta per brano).
    func replayPassage() {
        guard canReplay else { return }
        deliverDecision(true)
    }

    /// "Vai alle domande" dopo il primo ascolto del brano.
    func continueToQuestions() {
        guard canContinue else { return }
        deliverDecision(false)
    }

    /// "Non so": grammatica e lessico, domande chiuse e domande aperte dell'ascolto.
    func skip() {
        guard canSkip else { return }
        if stepKind == .question {
            deliverChoice(nil)
            return
        }
        skipRequested = true
        player.stop()
        capture.cancel()
    }

    /// Risposta chiusa con un pulsante (A, B o C).
    func choose(_ key: String) {
        guard stepKind == .question else { return }
        deliverChoice(key)
    }

    /// Esce dal test. `save = true`: resta `inProgress` e si riprende dalla sezione interrotta;
    /// `save = false`: il test viene annullato e cancellato.
    func exit(save: Bool) {
        cancelRun()
        AudioSessionManager.deactivate()
        if !save, let r = result, r.status == "inProgress" {
            WeakPointRegistry.shared.deleteAssessment(r)
        } else {
            try? context.save()
        }
        result = nil
        form = nil
        resetStep()
        phase = .idle
    }

    /// A test completato, dopo aver mostrato il profilo: torna a riposo.
    func finish() {
        result = nil
        form = nil
        resetStep()
        phase = .idle
    }

    /// Dopo `.profileFailed`: rimanda le risposte salvate a `/api/assess`.
    func retryProfile() {
        guard case .profileFailed = phase else { return }
        Task { await finalize() }
    }

    /// Chiamato dalla conversazione quando parte: un test in corso viene salvato e sospeso.
    func cancelForOtherActivity() {
        switch phase {
        case .idle, .completed: break
        default: exit(save: true)
        }
    }

    // MARK: - Prove automatiche in CI

    /// Solo con `-uiTestAutoAssessment`, dopo `prepare()`: finge un test in corso arrivato alla sezione `n`
    /// (come una ripresa con `nextSection` impostato). Il codice delle sezioni resta quello vero.
    func uiTestJump(toSection n: Int) {
        guard UITestOptions.autoAssessment != nil, case .intro = phase, let r = result else { return }
        let target: Int = min(max(n, 1), 4)
        r.nextSection = target
        section = target
        phase = .intro(section: target)
    }

    /// Solo prove in CI: tiene ferma la schermata per qualche secondo prima di usare il microfono,
    /// così si fa in tempo a catturarla. Senza l'argomento non fa nulla.
    private func uiTestHold(_ label: String) async {
        guard UITestOptions.autoAssessment != nil else { return }
        UITestOptions.log("test pausa di 25 s prima del microfono (" + label + ")")
        try? await Task.sleep(for: .seconds(25))
    }

    // MARK: - Esecuzione delle sezioni

    private func startRun(_ n: Int) {
        cancelRun()
        runTask = Task { await self.runSection(n) }
    }

    private func cancelRun() {
        runTask?.cancel()
        runTask = nil
        tickerTask?.cancel()
        tickerTask = nil
        capture.cancel()
        player.stop()
        deliverChoice(nil)
        deliverDecision(false)
    }

    private func runSection(_ n: Int) async {
        phase = .running
        section = n
        notices = []
        rereadRequested = false
        skipRequested = false
        resetStep()
        do {
            guard let client = ProxyClient.current else { throw ProxyError.tokenMissing }
            if UITestOptions.autoAssessment != nil {
                // Solo prove in CI: senza microfono si prosegue lo stesso e si registra cosa succede.
                let granted: Bool = await AudioSessionManager.requestMicrophone()
                UITestOptions.log("test microfono permesso=" + (granted ? "si" : "no"))
                do {
                    try AudioSessionManager.activate()
                    UITestOptions.log("test sessione audio attivata")
                } catch {
                    UITestOptions.log("test sessione audio ERRORE: " + String(describing: error))
                }
            } else {
                guard await AudioSessionManager.requestMicrophone() else { throw ProxyError.microphoneDenied }
                try AudioSessionManager.activate()
            }
            switch n {
            case 1: try await runReading(client)
            case 2: try await runSpeaking(client)
            case 3: try await runListening(client)
            default: try await runGrammar(client)
            }
            try Task.checkCancellation()
        } catch is CancellationError {
            return
        } catch {
            tickerTask?.cancel()
            capture.cancel()
            player.stop()
            AudioSessionManager.deactivate()
            let message: String
            if let e = error as? AssessmentError {
                message = e.localizedDescription
                errorKind = nil
            } else {
                let e = ProxyError.from(error)
                message = e.localizedDescription
                errorKind = e.kind
            }
            resetStep()
            phase = .sectionError(message)
            return
        }
        AudioSessionManager.deactivate()
        await completeSection(n)
    }

    private func completeSection(_ n: Int) async {
        guard let result else { return }
        result.requestJSON = try? JSONEncoder().encode(draft)
        result.nextSection = n + 1
        try? context.save()
        resetStep()
        if n < 4 {
            section = n + 1
            phase = .intro(section: n + 1)
        } else if UITestOptions.autoAssessment != nil {
            // Prova in CI: le sezioni precedenti non sono state svolte, il profilo non va chiesto a Opus.
            UITestOptions.log("test ultima sezione conclusa: profilo NON richiesto (prova automatica)")
            phase = .idle
        } else {
            await finalize()
        }
    }

    /// Calcola le misure dell'app, chiede il profilo a Opus e salva il risultato.
    private func finalize() async {
        guard let client = ProxyClient.current, let result, let form else { fail(ProxyError.tokenMissing); return }
        phase = .computing
        var request = draft
        let computed = AssessmentScoring.computed(from: draft, form: form)
        request.computed = computed
        do {
            let response = try await client.assess(request)
            result.profileJSON = try JSONEncoder().encode(response.profile)
            result.computedJSON = try? JSONEncoder().encode(computed)
            result.rawMetricsJSON = try? JSONEncoder().encode(AssessmentScoring.rawMetrics(request: draft, profile: response.profile))
            result.rubricVersion = response.meta.rubricVersion
            result.model = response.meta.model
            result.formVersion = response.meta.formVersion ?? form.version
            result.scoringVersion = AssessmentScoring.version
            result.takenAt = Date()
            result.status = "completed"
            result.nextSection = 5
            try? context.save()
            WeakPointRegistry.shared.record(profile: response.profile, result: result)
            AssessmentAnalytics.recalibrate(in: context)
            AppSettings.reminderSnoozedUntil = nil
            await ReminderService.shared.refresh()
            completedResult = result
            phase = .completed
        } catch {
            let e = ProxyError.from(error)
            errorKind = e.kind
            phase = .profileFailed(e.localizedDescription)
        }
    }

    // MARK: Sezione 1: lettura

    private func runReading(_ client: ProxyClient) async throws {
        guard let form else { return }
        let items = form.reading.sentences + [form.reading.paragraph]
        stepCount = items.count
        var measured: [AssessRequest.ReadingItem] = []
        for (i, item) in items.enumerated() {
            stepIndex = i
            let isParagraph = item.id.hasSuffix("-rp")
            let config = UtteranceCapture.Config(
                referenceText: item.text,
                maxSeconds: isParagraph ? 100 : 30,
                endSilence: .milliseconds(isParagraph ? 3000 : 2200),
                noSpeechSeconds: 25,
                segmentationSilenceMs: isParagraph ? 2000 : 800
            )
            rereadUsed = false
            var output: UtteranceCapture.Output?
            repeat {
                rereadRequested = false
                setStep(.reading, title: isParagraph ? "Brano finale" : "Frase \(i + 1) di \(items.count - 1)",
                        prompt: item.text, instruction: "Leggi ad alta voce.", id: item.id)
                canReread = !rereadUsed
                output = try await listen(client, config)
            } while rereadRequested
            canReread = false
            if let p = output?.pronunciation { measured.append(.init(id: item.id, pronunciation: p)) }
        }
        guard !measured.isEmpty else { throw AssessmentError.noSpeech(section: 1) }
        draft.reading = .init(items: measured)
    }

    // MARK: Sezione 2: parlato spontaneo

    private func runSpeaking(_ client: ProxyClient) async throws {
        guard let form else { return }
        let tasks = form.speaking.tasks
        stepCount = tasks.count
        var done: [AssessRequest.SpeakingTask] = []
        for (i, task) in tasks.enumerated() {
            stepIndex = i
            let taskOutline: [String] = task.outline ?? []
            setStep(.speakingPrep, title: "Compito \(i + 1) di \(tasks.count)", prompt: task.prompt,
                    instruction: "Ascolta la consegna e leggi la traccia: hai qualche secondo per pensare.",
                    outline: taskOutline, id: task.id)
            activity = .playing
            await player.speakOnce(task.prompt, client: client)
            try Task.checkCancellation()
            var left = task.prepSeconds
            while left > 0 {
                secondsRemaining = left
                try await Task.sleep(for: .seconds(1))
                left -= 1
            }
            setStep(.speaking, title: "Compito \(i + 1) di \(tasks.count)", prompt: task.prompt,
                    instruction: "Parla. Quando hai finito, tocca «Ho finito».", outline: taskOutline, id: task.id)
            canFinish = true
            startTicker(seconds: task.maxSeconds)
            let output = try await listen(client, .init(
                referenceText: nil, maxSeconds: Double(task.maxSeconds), endSilence: .seconds(5), noSpeechSeconds: 20
            ))
            tickerTask?.cancel()
            canFinish = false
            done.append(.init(
                id: task.id,
                durationSeconds: ((output?.durationSeconds ?? 0) * 10).rounded() / 10,
                transcript: String((output?.text ?? "").prefix(4000)),
                pronunciation: output?.pronunciation
            ))
        }
        guard done.contains(where: { !$0.transcript.isEmpty }) else { throw AssessmentError.noSpeech(section: 2) }
        draft.speaking = .init(tasks: done)
    }

    // MARK: Sezione 3: ascolto

    nonisolated private static func fetchAudio(_ client: ProxyClient, _ passage: AssessmentForm.Passage) async throws -> Data? {
        do {
            return try await client.tts(passage.text, speed: SpeechSpeed(rawValue: passage.speed) ?? .normal, voice: passage.voice)
        } catch ProxyError.api(_, let code, _) where code == "voice_not_supported" {
            return nil
        }
    }

    private func runListening(_ client: ProxyClient) async throws {
        guard let form else { return }
        let passages = form.listening.passages
        stepCount = passages.count
        // Tutti i brani si scaricano subito, in parallelo: tra un brano e l'altro non c'è attesa.
        let audioTasks: [Task<Data?, Error>] = passages.map { passage in
            Task { try await Self.fetchAudio(client, passage) }
        }
        defer { for t in audioTasks { t.cancel() } }

        var results: [AssessRequest.ListeningPassage] = []
        for (i, passage) in passages.enumerated() {
            stepIndex = i
            let passageTitle: String = "Brano \(i + 1) di \(passages.count)"
            setStep(.listening, title: passageTitle, prompt: "", instruction: "Ascolta il brano.", id: passage.id)
            activity = .processing
            uiTestReplayUsed = false
            let fetchStart: Date = Date()
            guard let audio = try await audioTasks[i].value else {
                uiTestAudioNote = "scaricato=no (voce non supportata dal server)"
                notices.append("Sezione ascolto saltata: il server non ha le voci del test.")
                return
            }
            let fetchMs: Int = Int(Date().timeIntervalSince(fetchStart) * 1000)
            let audioInfo: String = "brano=" + passage.id + " velocita=" + passage.speed + " scaricato=si byte=" + String(audio.count)
                + " attesaScaricamentoMs=" + String(fetchMs)
            uiTestAudioNote = audioInfo + " riprodotto=in corso"
            activity = .playing
            let playStart: Date = Date()
            let played: Bool = await player.speakOnce(audio: audio)
            let playMs: Int = Int(Date().timeIntervalSince(playStart) * 1000)
            uiTestAudioNote = audioInfo + " riprodotto=" + (played ? "si" : "no") + " durataMs=" + String(playMs)
            try Task.checkCancellation()

            // Riascolto: una volta sola per brano, con l'audio già scaricato (nessuna seconda chiamata al proxy).
            var replayed = false
            setStep(.listening, title: passageTitle, prompt: "",
                    instruction: "Hai sentito il brano. Puoi riascoltarlo una volta sola, poi rispondi alle domande.", id: passage.id)
            activity = .idle
            canReplay = true
            canContinue = true
            let wantsReplay: Bool = await waitForDecision()
            try Task.checkCancellation()
            canReplay = false
            canContinue = false
            if wantsReplay {
                replayed = true
                uiTestReplayUsed = true
                setStep(.listening, title: passageTitle, prompt: "", instruction: "Ascolta di nuovo il brano.", id: passage.id)
                activity = .playing
                let replayStart: Date = Date()
                let replayPlayed: Bool = await player.speakOnce(audio: audio)
                let replayMs: Int = Int(Date().timeIntervalSince(replayStart) * 1000)
                uiTestAudioNote = audioInfo + " riascolto=si riprodotto=" + (replayPlayed ? "si" : "no") + " durataMs=" + String(replayMs)
                try Task.checkCancellation()
            }

            var closed: [AssessRequest.ClosedAnswer] = []
            for (qi, q) in passage.questions.enumerated() {
                setStep(.question, title: "\(passageTitle) · domanda \(qi + 1) di \(passage.questions.count)",
                        prompt: q.text, instruction: "Rispondi con A, B o C, a voce o toccando. Se non lo sai, tocca «Non so».",
                        options: q.options, id: q.id)
                canSkip = true
                let chosen = try await askClosed(client, q)
                canSkip = false
                closed.append(.init(id: q.id, chosen: chosen, correct: chosen == q.answer))
            }

            setStep(.openQuestion, title: "\(passageTitle) · domanda aperta",
                    prompt: passage.open.text, instruction: "Rispondi a voce, con frasi semplici. Se non lo sai, tocca «Non so».", id: passage.open.id)
            canSkip = true
            skipRequested = false
            activity = .playing
            await player.speakOnce(passage.open.text, client: client)
            try Task.checkCancellation()
            var openText = ""
            if !skipRequested {
                let output = try await listen(client, .init(referenceText: nil, maxSeconds: 75, endSilence: .seconds(4), noSpeechSeconds: 20))
                if !skipRequested { openText = output?.text ?? "" }
            }
            canSkip = false
            results.append(.init(id: passage.id, closed: closed, openTranscript: String(openText.prefix(2000)), replayed: replayed))
        }
        draft.listening = .init(passages: results)
    }

    /// Attende la scelta tra "Riascolta" (true) e "Vai alle domande" (false).
    private func waitForDecision() async -> Bool {
        if Task.isCancelled { return false }
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            decisionContinuation = c
        }
    }

    private func deliverDecision(_ replay: Bool) {
        guard let c = decisionContinuation else { return }
        decisionContinuation = nil
        c.resume(returning: replay)
    }

    private func deliverChoice(_ value: String?) {
        guard let c = choiceContinuation else { return }
        choiceContinuation = nil
        c.resume(returning: value)
    }

    /// Domanda chiusa: il tutor la legge con le opzioni; si risponde col pulsante o a voce (lettera o testo
    /// dell'opzione). Se la voce non è chiara si richiede una volta, poi la risposta resta `null`.
    private func askClosed(_ client: ProxyClient, _ q: AssessmentForm.Question) async throws -> String? {
        let spoken = q.text + " " + q.options.map { "\($0.key): \($0.text)" }.joined(separator: ". ") + ". A, B or C?"
        let config = UtteranceCapture.Config(referenceText: nil, maxSeconds: 30, endSilence: .milliseconds(2000), noSpeechSeconds: 20)
        activity = .playing
        let driver = Task { [weak self] in
            guard let self else { return }
            await self.player.speakOnce(spoken, client: client)
            if Task.isCancelled { return }
            await self.uiTestHold("domanda chiusa")
            if Task.isCancelled { return }
            for attempt in 0..<2 {
                self.activity = .listening
                guard let token = try? await self.speechToken(client) else { break }
                let output = try? await self.capture.capture(token: token.token, region: token.region, config: config)
                if Task.isCancelled { return }
                if let output, let key = Self.parseChoice(output.text, options: q.options) {
                    self.deliverChoice(key)
                    return
                }
                if attempt == 0 {
                    await self.player.speakOnce("Sorry, A, B or C?", client: client)
                    if Task.isCancelled { return }
                }
            }
            self.deliverChoice(nil)
        }
        let choice: String? = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            choiceContinuation = c
        }
        driver.cancel()
        capture.cancel()
        player.stop()
        try Task.checkCancellation()
        return choice
    }

    /// Lettera detta a voce o opzione ripetuta (sovrapposizione di parole). nil se non chiaro.
    nonisolated static func parseChoice(_ text: String, options: [AssessmentForm.Option]) -> String? {
        let tokens = text.lowercased().split(whereSeparator: { !$0.isLetter }).map { String($0) }
        guard !tokens.isEmpty else { return nil }
        if tokens.count >= 3 {
            let spoken = Set(tokens)
            var bestKey: String?
            var bestScore = 0.0
            for o in options {
                let words = Set(o.text.lowercased().split(whereSeparator: { !$0.isLetter }).map { String($0) })
                guard !words.isEmpty else { continue }
                let score = Double(words.intersection(spoken).count) / Double(words.count)
                if score > bestScore { bestScore = score; bestKey = o.key }
            }
            if let bestKey, bestScore >= 0.6 { return bestKey }
        }
        let letters: [String: String] = ["a": "A", "ay": "A", "b": "B", "be": "B", "bee": "B", "c": "C", "see": "C", "sea": "C", "cee": "C"]
        for t in tokens {
            if let key = letters[t], options.contains(where: { $0.key == key }) { return key }
        }
        return nil
    }

    // MARK: Sezione 4: grammatica e lessico

    private func runGrammar(_ client: ProxyClient) async throws {
        guard let form else { return }
        let items = form.grammar.items
        stepCount = items.count
        var answers: [AssessRequest.GrammarAnswer] = []
        for (i, item) in items.enumerated() {
            stepIndex = i
            setStep(.grammar, title: "Frase \(i + 1) di \(items.count)", prompt: item.prompt, instruction: item.instruction, id: item.id)
            canSkip = true
            skipRequested = false
            activity = .playing
            await player.speakOnce(item.instruction + " " + item.prompt.replacingOccurrences(of: "___", with: "blank"), client: client)
            try Task.checkCancellation()
            var text = ""
            if !skipRequested {
                let output = try await listen(client, .init(referenceText: nil, maxSeconds: 40, endSilence: .milliseconds(3500), noSpeechSeconds: 20))
                if !skipRequested { text = output?.text ?? "" }
            }
            canSkip = false
            answers.append(.init(id: item.id, transcript: String(text.prefix(1000))))
        }
        draft.grammar = .init(items: answers)
    }

    // MARK: Utilità

    private func speechToken(_ client: ProxyClient) async throws -> ProxyClient.SpeechToken {
        if let cachedToken, Date().timeIntervalSince(cachedTokenAt) < 8 * 60 { return cachedToken }
        let token = try await client.speechToken()
        cachedToken = token
        cachedTokenAt = Date()
        return token
    }

    /// Ascolta una risposta. Ritorna nil solo se la registrazione è stata interrotta da "Rileggi" o "Non so";
    /// negli altri casi di annullamento (uscita dal test) lancia `CancellationError`.
    private func listen(_ client: ProxyClient, _ config: UtteranceCapture.Config) async throws -> UtteranceCapture.Output? {
        await uiTestHold("registrazione")
        try Task.checkCancellation()
        let token = try await speechToken(client)
        activity = .listening
        partialText = ""
        let output = try await capture.capture(token: token.token, region: token.region, config: config)
        activity = .processing
        if output == nil && !(rereadRequested || skipRequested) { throw CancellationError() }
        try Task.checkCancellation()
        return output
    }

    private func setStep(_ kind: StepKind, title: String, prompt: String, instruction: String,
                         options: [AssessmentForm.Option] = [], outline: [String] = [], id: String = "") {
        currentItemId = id
        stepKind = kind
        stepTitle = title
        promptText = prompt
        instructionText = instruction
        self.options = options
        self.outline = outline
        canReread = false
        canReplay = false
        canContinue = false
        canSkip = false
        canFinish = false
        partialText = ""
        secondsRemaining = nil
        tickerTask?.cancel()
    }

    private func resetStep() {
        currentItemId = ""
        stepKind = .none
        stepTitle = ""
        promptText = ""
        instructionText = ""
        options = []
        outline = []
        activity = .idle
        partialText = ""
        secondsRemaining = nil
        canReread = false
        canReplay = false
        canContinue = false
        canSkip = false
        canFinish = false
    }

    private func startTicker(seconds: Int) {
        tickerTask?.cancel()
        secondsRemaining = seconds
        tickerTask = Task { [weak self] in
            var left = seconds
            while left > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                left -= 1
                secondsRemaining = left
            }
        }
    }
}
