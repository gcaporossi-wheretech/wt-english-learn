import Foundation
import MicrosoftCognitiveServicesSpeech

/// Riconoscimento continuo con Azure Speech e Pronunciation Assessment senza testo di riferimento.
/// Il turno finisce dopo `AppSettings.endOfTurnSilence` di silenzio: niente pulsanti, adatto all'auto.
@MainActor
final class SpeechRecognizerService {
    struct Turn { let text: String; let pronunciation: PronunciationSummary? }

    var onPartial: ((String) -> Void)?
    var onSpeechStarted: (() -> Void)?
    var onTurn: ((Turn) -> Void)?

    private var recognizer: SPXSpeechRecognizer?
    private var texts: [String] = []
    private var segments: [[String: Any]] = []
    private var endOfTurnTask: Task<Void, Never>?
    private(set) var isRunning = false

    func start(token: String, region: String) throws {
        let speechConfig = try SPXSpeechConfiguration(authorizationToken: token, region: region)
        speechConfig.speechRecognitionLanguage = "en-US" // la prosodia è disponibile solo in en-US
        speechConfig.outputFormat = .detailed
        // Frasi più lunghe prima di spezzare: si parla in auto, con pause naturali.
        speechConfig.setPropertyTo("800", by: .speechSegmentationSilenceTimeoutMs)

        let audioConfig = SPXAudioConfiguration()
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
        self.recognizer = recognizer
        isRunning = true
    }

    /// I token Azure durano 10 minuti: il motore li rinnova durante le sessioni lunghe.
    func updateToken(_ token: String) {
        recognizer?.authorizationToken = token
    }

    func stop() {
        endOfTurnTask?.cancel()
        try? recognizer?.stopContinuousRecognition()
        recognizer = nil
        isRunning = false
        reset()
    }

    /// Scarta quello che è stato sentito finora (es. mentre il tutor stava pensando).
    func reset() {
        texts = []
        segments = []
        endOfTurnTask?.cancel()
    }

    private func handlePartial(_ text: String) {
        guard !text.isEmpty else { return }
        endOfTurnTask?.cancel()
        if texts.isEmpty { onSpeechStarted?() }
        onPartial?((texts + [text]).joined(separator: " "))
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
