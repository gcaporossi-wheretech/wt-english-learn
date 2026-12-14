import AVFoundation

/// Coda di frasi del tutor: il TTS di ogni frase parte appena la frase è completa (prefetch),
/// la riproduzione è in ordine. Se il TTS del proxy non c'è, usa la voce di sistema.
@MainActor
final class SpeechPlayer: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    var onFirstAudio: (() -> Void)?
    var onFinished: (() -> Void)?
    private(set) var isPlaying = false
    /// Velocità corrente, cambiata dall'utente a voce; resta finché non chiede altro.
    var speed: SpeechSpeed = .normal

    private var queue: [(text: String, audio: Task<Data?, Never>)] = []
    private var player: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var generation = 0
    private var streamEnded = false
    private var continuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func begin() {
        stop()
        streamEnded = false
    }

    func enqueue(_ text: String, client: ProxyClient) {
        let speed = self.speed
        let audio = Task { try? await client.tts(text, speed: speed) }
        queue.append((text, audio))
        if !isPlaying { Task { await playLoop(generation) } }
    }

    /// Nessuna frase in arrivo: a coda vuota il turno del tutor è finito.
    func endOfStream() {
        streamEnded = true
        if !isPlaying { onFinished?() }
    }

    func stop() {
        generation += 1
        queue.forEach { $0.audio.cancel() }
        queue = []
        player?.stop()
        synthesizer.stopSpeaking(at: .immediate)
        continuation?.resume()
        continuation = nil
        isPlaying = false
    }

    private func playLoop(_ gen: Int) async {
        isPlaying = true
        while gen == generation, !queue.isEmpty {
            let item = queue.removeFirst()
            let data = await item.audio.value
            guard gen == generation else { return }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                continuation = c
                if let data, let p = try? AVAudioPlayer(data: data) {
                    player = p
                    p.delegate = self
                    p.play()
                } else {
                    let u = AVSpeechUtterance(string: item.text)
                    u.voice = AVSpeechSynthesisVoice(language: "en-GB")
                    u.rate = speed.systemRate
                    synthesizer.speak(u)
                }
                onFirstAudio?()
                onFirstAudio = nil
            }
        }
        guard gen == generation else { return }
        isPlaying = false
        if streamEnded { onFinished?() }
    }

    private func resumeContinuation() {
        continuation?.resume()
        continuation = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.resumeContinuation() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.resumeContinuation() }
    }
}
