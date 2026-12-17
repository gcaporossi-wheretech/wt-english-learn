import AVFoundation
import Foundation
import MicrosoftCognitiveServicesSpeech

/// Riconoscimento continuo con Azure Speech e Pronunciation Assessment senza testo di riferimento.
/// Il turno finisce dopo `AppSettings.endOfTurnSilence` di silenzio: niente pulsanti, adatto all'auto.
@MainActor
final class SpeechRecognizerService {
    struct Turn { let text: String; let pronunciation: PronunciationSummary? }

    var onPartial: ((String) -> Void)?
    /// Parlato rilevato, con il testo parziale finora: arriva a ogni parziale (chi la usa decide se basta, es. barge-in).
    var onSpeechStarted: ((String) -> Void)?
    var onTurn: ((Turn) -> Void)?
    /// Il microfono non si è potuto riavviare dopo un cambio di rotta o un guasto.
    var onFatal: ((Error) -> Void)?

    private var recognizer: SPXSpeechRecognizer?
    private var gate: MicrophoneGate?
    private var gateGeneration = 0
    private var gateRestarts = 0
    private var gateDisabled = false
    private var token = ""
    private var region = ""
    private var routeObserver: NSObjectProtocol?
    private var texts: [String] = []
    private var segments: [[String: Any]] = []
    private var endOfTurnTask: Task<Void, Never>?
    private(set) var isRunning = false

    /// Livello e stato del cancello; nil se l'ascolto non passa dal cancello (cuffie, `high`, ripiego).
    var liveInput: MicrophoneGate.Snapshot? { gate?.snapshot }

    /// Il tutor sta parlando: il cancello alza la soglia per non captare la sua eco.
    func setTutorSpeaking(_ speaking: Bool) {
        gate?.setTutorSpeaking(speaking)
    }

    func start(token: String, region: String) throws {
        self.token = token
        self.region = region
        gateRestarts = 0
        gateDisabled = false
        stopRecognizerAndGate()
        try startRecognizer()
        isRunning = true
        if routeObserver == nil {
            routeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
            ) { @Sendable [weak self] note in
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                Task { @MainActor [weak self] in self?.handleRouteChange(reason: raw) }
            }
        }
    }

    /// I token Azure durano 10 minuti: il motore li rinnova durante le sessioni lunghe.
    func updateToken(_ token: String) {
        self.token = token
        recognizer?.authorizationToken = token
    }

    func stop() {
        endOfTurnTask?.cancel()
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        stopRecognizerAndGate()
        isRunning = false
        reset()
    }

    /// Scarta quello che è stato sentito finora (es. mentre il tutor stava pensando).
    func reset() {
        texts = []
        segments = []
        endOfTurnTask?.cancel()
    }

    // MARK: - Ingresso audio

    private func stopRecognizerAndGate() {
        try? recognizer?.stopContinuousRecognition()
        recognizer = nil
        gate?.stop()
        gate = nil
    }

    /// Avvia il riconoscimento. Con altoparlante del telefono passa dal cancello (`MicrophoneGate`); se non è
    /// possibile o qualcosa fallisce ripiega sul microfono aperto direttamente dall'SDK.
    private func startRecognizer() throws {
        let speechConfig = try SPXSpeechConfiguration(authorizationToken: token, region: region)
        speechConfig.speechRecognitionLanguage = "en-US" // la prosodia è disponibile solo in en-US
        speechConfig.outputFormat = .detailed
        // Frasi più lunghe prima di spezzare: si parla in auto, con pause naturali.
        speechConfig.setPropertyTo("800", by: .speechSegmentationSilenceTimeoutMs)

        gateGeneration += 1
        let generation = gateGeneration
        if !gateDisabled, MicrophoneGate.isWanted(),
           let started = MicrophoneGate.start(sensitivity: AppSettings.micSensitivity, onFailure: { @Sendable [weak self] kind in
               Task { @MainActor [weak self] in self?.handleGateFailure(kind, generation: generation) }
           }) {
            do {
                self.recognizer = try beginRecognition(speechConfig, audioConfig: started.audioConfig)
                self.gate = started.gate
                return
            } catch {
                started.gate.stop()
                UITestOptions.log("riconoscimento con cancello ERRORE, ripiego: " + String(describing: error))
            }
        }
        self.recognizer = try beginRecognition(speechConfig, audioConfig: SPXAudioConfiguration())
    }

    private func beginRecognition(_ speechConfig: SPXSpeechConfiguration, audioConfig: SPXAudioConfiguration) throws -> SPXSpeechRecognizer {
        let recognizer = try SPXSpeechRecognizer(speechConfiguration: speechConfig, audioConfiguration: audioConfig)

        let pa = try SPXPronunciationAssessmentConfiguration(
            "",
            gradingSystem: .hundredMark,
            granularity: .phoneme,
            enableMiscue: false
        )
        pa.phonemeAlphabet = "IPA"
        pa.enableProsodyAssessment()
        try pa.apply(to: recognizer)

        // @Sendable: l'SDK chiama i gestori su un suo thread. Senza, la closure eredita l'isolamento al
        // MainActor della classe e il controllo di Swift 6 fa terminare l'app (crash del 16/12/2026).
        recognizer.addRecognizingEventHandler { @Sendable [weak self] _, evt in
            let text = evt.result.text ?? ""
            Task { @MainActor [weak self] in self?.handlePartial(text) }
        }
        recognizer.addRecognizedEventHandler { @Sendable [weak self] _, evt in
            guard evt.result.reason == .recognizedSpeech, let text = evt.result.text, !text.isEmpty else { return }
            let json = evt.result.properties?.getPropertyBy(.speechServiceResponseJsonResult) ?? ""
            Task { @MainActor [weak self] in self?.handleRecognized(text, json: json) }
        }
        try recognizer.startContinuousRecognition()
        return recognizer
    }

    /// Riavvia il solo ingresso (la sessione resta). Si perde il parlato in corso.
    private func restartInput(reason: String) {
        guard isRunning else { return }
        UITestOptions.log("riavvio ingresso audio: " + reason)
        stopRecognizerAndGate()
        reset()
        do {
            try startRecognizer()
        } catch {
            isRunning = false
            onFatal?(error)
        }
    }

    private func handleGateFailure(_ kind: MicrophoneGate.FailureKind, generation: Int) {
        guard isRunning, generation == gateGeneration, gate != nil else { return }
        switch kind {
        case .noAudio:
            gateDisabled = true
        case .engineStopped:
            gateRestarts += 1
            if gateRestarts > 2 { gateDisabled = true }
        }
        restartInput(reason: kind == .noAudio ? "cancello senza audio" : "engine fermato")
    }

    /// Cuffie collegate o scollegate: cambia se serve il cancello. Le altre variazioni (tra cui quelle
    /// provocate da noi con l'override sull'altoparlante) si ignorano.
    private func handleRouteChange(reason: UInt?) {
        guard isRunning, let reason,
              reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue
                || reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
        let wantsGate: Bool = !gateDisabled && MicrophoneGate.isWanted()
        if wantsGate != (gate != nil) { restartInput(reason: "cambio di rotta") }
    }

    private func handlePartial(_ text: String) {
        guard !text.isEmpty else { return }
        endOfTurnTask?.cancel()
        let combined: String = (texts + [text]).joined(separator: " ")
        onSpeechStarted?(combined)
        onPartial?(combined)
    }

    private func handleRecognized(_ text: String, json: String) {
        texts.append(text)
        if let data = json.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            segments.append(obj)
        }
        onPartial?(texts.joined(separator: " "))
        endOfTurnTask?.cancel()
        endOfTurnTask = Task { [weak self] in
            try? await Task.sleep(for: AppSettings.endOfTurnSilence)
            guard !Task.isCancelled else { return }
            self?.finishTurn()
        }
    }

    private func finishTurn() {
        let text = texts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let summary = PronunciationSummary.from(segments: segments)
        reset()
        if !text.isEmpty { onTurn?(Turn(text: text, pronunciation: summary)) }
    }
}
