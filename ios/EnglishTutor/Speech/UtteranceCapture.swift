import Foundation
import MicrosoftCognitiveServicesSpeech

/// Una registrazione per volta con Azure Speech, per il test di livello: legge un testo (con testo di
/// riferimento: Pronunciation Assessment scripted) o raccoglie una risposta libera. Finisce da sola dopo
/// un silenzio, a tempo scaduto o su richiesta.
@MainActor
final class UtteranceCapture {
    struct Config {
        /// Se presente, valutazione scripted (accuratezza, fluenza, completezza, prosodia).
        var referenceText: String?
        /// Durata massima della registrazione.
        var maxSeconds: Double
        /// Silenzio dopo l'ultima frase riconosciuta che chiude la risposta.
        var endSilence: Duration
        /// Se nessuno parla entro questo tempo, la risposta è vuota.
        var noSpeechSeconds: Double
        /// Pausa tra una frase e l'altra prima che Azure spezzi il segmento (ms).
        var segmentationSilenceMs: Int = 800
    }

    struct Output {
        let text: String
        let pronunciation: PronunciationSummary?
        let durationSeconds: Double
    }

    /// Testo parziale riconosciuto finora (per mostrarlo a schermo).
    var onPartial: ((String) -> Void)?

    private var recognizer: SPXSpeechRecognizer?
    /// Cancello di livello sul microfono (altoparlante del telefono); nil con cuffie, `high` o ripiego.
    private var gate: MicrophoneGate?
    private var config: Config?
    private var texts: [String] = []
    private var segments: [[String: Any]] = []
    private var continuation: CheckedContinuation<Output?, Never>?
    private var endTask: Task<Void, Never>?
    private var deadlineTask: Task<Void, Never>?
    private var noSpeechTask: Task<Void, Never>?
    private var firstSpeechAt: ContinuousClock.Instant?
    private var lastRecognizedAt: ContinuousClock.Instant?
    private var generation = 0

    var isCapturing: Bool { continuation != nil }

    /// Registra una risposta. Ritorna nil se la registrazione è stata annullata con `cancel()`.
    /// Lancia se Azure non parte (token, rete, microfono).
    func capture(token: String, region: String, config: Config) async throws -> Output? {
        cancel()
        try startRecognizer(token: token, region: region, config: config)
        return await withCheckedContinuation { (c: CheckedContinuation<Output?, Never>) in
            continuation = c
            deadlineTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(config.maxSeconds))
                guard !Task.isCancelled else { return }
                self?.finish()
            }
            noSpeechTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(config.noSpeechSeconds))
                guard !Task.isCancelled else { return }
                self?.finishIfSilent()
            }
        }
    }

    /// "Ho finito": chiude dopo una breve attesa, così l'ultima frase viene riconosciuta.
    func finishSoon() {
        guard continuation != nil else { return }
        endTask?.cancel()
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    /// Annulla senza risultato.
    func cancel() {
        guard let c = continuation else { return }
        continuation = nil
        teardown()
        c.resume(returning: nil)
    }

    // MARK: - Interni

    private func startRecognizer(token: String, region: String, config: Config) throws {
        teardown()
        self.config = config
        texts = []
        segments = []
        firstSpeechAt = nil
        lastRecognizedAt = nil
        generation += 1
        let gen = generation

        let speechConfig = try SPXSpeechConfiguration(authorizationToken: token, region: region)
        speechConfig.speechRecognitionLanguage = "en-US" // la prosodia è disponibile solo in en-US
        speechConfig.outputFormat = .detailed
        speechConfig.setPropertyTo(String(config.segmentationSilenceMs), by: .speechSegmentationSilenceTimeoutMs)

        // Come nella conversazione: con l'altoparlante del telefono passa dal cancello; se non parte o
        // l'avvio fallisce, ripiego sul microfono aperto dall'SDK. Un guasto a registrazione avviata
        // (engine fermato) qui non si riavvia: la risposta resta vuota e il test la tratta come tale.
        if MicrophoneGate.isWanted(),
           let started = MicrophoneGate.start(sensitivity: AppSettings.micSensitivity, onFailure: { @Sendable kind in
               UITestOptions.log("cancello test di livello guasto: " + String(describing: kind))
           }) {
            do {
                self.recognizer = try beginRecognition(speechConfig, audioConfig: started.audioConfig, config: config, gen)
                self.gate = started.gate
                return
            } catch {
                started.gate.stop()
                UITestOptions.log("test di livello: cancello ERRORE, ripiego: " + String(describing: error))
            }
        }
        self.recognizer = try beginRecognition(speechConfig, audioConfig: SPXAudioConfiguration(), config: config, gen)
    }

    private func beginRecognition(_ speechConfig: SPXSpeechConfiguration, audioConfig: SPXAudioConfiguration,
                                  config: Config, _ gen: Int) throws -> SPXSpeechRecognizer {
        let recognizer = try SPXSpeechRecognizer(speechConfiguration: speechConfig, audioConfiguration: audioConfig)

        let pa = try SPXPronunciationAssessmentConfiguration(
            config.referenceText ?? "",
            gradingSystem: .hundredMark,
            granularity: .phoneme,
            enableMiscue: config.referenceText != nil
        )
        pa.phonemeAlphabet = "IPA"
        pa.enableProsodyAssessment()
        try pa.apply(to: recognizer)

        // @Sendable: l'SDK chiama i gestori su un suo thread. Senza, la closure eredita l'isolamento al
        // MainActor della classe e il controllo di Swift 6 fa terminare l'app (crash del 16/12/2026).
        recognizer.addRecognizingEventHandler { @Sendable [weak self] _, evt in
            let text = evt.result.text ?? ""
            Task { @MainActor [weak self] in self?.handlePartial(text, gen) }
        }
        recognizer.addRecognizedEventHandler { @Sendable [weak self] _, evt in
            guard evt.result.reason == .recognizedSpeech, let text = evt.result.text, !text.isEmpty else { return }
            let json = evt.result.properties?.getPropertyBy(.speechServiceResponseJsonResult) ?? ""
            Task { @MainActor [weak self] in self?.handleRecognized(text, json: json, gen) }
        }
        try recognizer.startContinuousRecognition()
        return recognizer
    }

    private func teardown() {
        endTask?.cancel()
        deadlineTask?.cancel()
        noSpeechTask?.cancel()
        generation += 1
        try? recognizer?.stopContinuousRecognition()
        recognizer = nil
        gate?.stop()
        gate = nil
    }

    private func handlePartial(_ text: String, _ gen: Int) {
        guard gen == generation, continuation != nil, !text.isEmpty else { return }
        endTask?.cancel()
        noSpeechTask?.cancel()
        if firstSpeechAt == nil { firstSpeechAt = ContinuousClock.now }
        onPartial?((texts + [text]).joined(separator: " "))
    }

    private func handleRecognized(_ text: String, json: String, _ gen: Int) {
        guard gen == generation, continuation != nil, let config else { return }
        texts.append(text)
        if firstSpeechAt == nil { firstSpeechAt = ContinuousClock.now }
        lastRecognizedAt = ContinuousClock.now
        if let data = json.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            segments.append(obj)
        }
        noSpeechTask?.cancel()
        onPartial?(texts.joined(separator: " "))
        endTask?.cancel()
        let silence = config.endSilence
        endTask = Task { [weak self] in
            try? await Task.sleep(for: silence)
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func finishIfSilent() {
        if texts.isEmpty { finish() }
    }

    private func finish() {
        guard let c = continuation else { return }
        continuation = nil
        let text = texts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let summary = PronunciationSummary.from(segments: segments, referenceText: config?.referenceText)
        var seconds = 0.0
        if let start = firstSpeechAt, let end = lastRecognizedAt {
            let comps = (end - start).components
            seconds = Double(comps.seconds) + Double(comps.attoseconds) / 1e18
        }
        teardown()
        c.resume(returning: Output(text: text, pronunciation: summary, durationSeconds: max(seconds, 0)))
    }
}
