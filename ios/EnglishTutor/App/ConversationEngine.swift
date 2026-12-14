import Foundation
import Observation
import SwiftData

/// Il cuore dell'app, condiviso da iPhone e CarPlay: ascolto a mani libere, risposta in streaming,
/// voce frase per frase, barge-in, salvataggio in SwiftData.
@MainActor
@Observable
final class ConversationEngine {
    static let shared = ConversationEngine()

    enum State: Equatable { case idle, starting, listening, thinking, speaking, error(String) }

    private(set) var state: State = .idle
    private(set) var partialText = ""
    private(set) var lastPronunciation: PronunciationSummary?
    private(set) var session: TutorSession?
    private(set) var latenciesMs: [Int] = []

    var weakPoints: [String] = UserDefaults.standard.stringArray(forKey: "weakPoints") ?? [] {
        didSet { UserDefaults.standard.set(weakPoints, forKey: "weakPoints") }
    }

    private let recognizer = SpeechRecognizerService()
    private let player = SpeechPlayer()
    private var topic: ProxyClient.Topic?
    private var replyTask: Task<Void, Never>?
    private var tokenTask: Task<Void, Never>?
    private var context: ModelContext { DataStore.shared.container.mainContext }

    private var client: ProxyClient? {
        guard let token = Keychain.get("appToken"), !token.isEmpty else { return nil }
        return ProxyClient(baseURL: AppConfig.proxyBaseURL, token: token)
    }

    private init() {
        recognizer.onPartial = { [weak self] text in self?.partialText = text }
        recognizer.onSpeechStarted = { [weak self] in self?.userStartedSpeaking() }
        recognizer.onTurn = { [weak self] turn in self?.userFinished(turn) }
    }

    var isActive: Bool { state != .idle && !isError }
    private var isError: Bool { if case .error = state { true } else { false } }

    // MARK: - Avvio e fine

    /// Avvia una conversazione: libera (argomento proposto a voce) o su un tema di attualità.
    func start(topic: ProxyClient.Topic? = nil) async {
        guard let client else { state = .error("Imposta il token di accesso nelle impostazioni."); return }
        stop()
        state = .starting
        do {
            guard await AudioSessionManager.requestMicrophone() else { throw ProxyClient.ProxyError.server("Serve il permesso del microfono.") }
            try AudioSessionManager.activate()
            let token = try await client.speechToken()
            try recognizer.start(token: token.token, region: token.region)
            scheduleTokenRefresh(client)
            self.topic = topic
            let newSession = TutorSession(mode: topic == nil ? "free" : "news", topicTitle: topic?.title)
            context.insert(newSession)
            session = newSession
            if let topic {
                // Il tutor apre lui la conversazione sul tema scelto.
                send(text: "Let's talk about this: \(topic.title)", pronunciation: nil)
            } else {
                state = .listening
            }
        } catch {
            stop()
            state = .error(error.localizedDescription)
        }
    }

    func stop() {
        replyTask?.cancel()
        tokenTask?.cancel()
        player.stop()
        recognizer.stop()
        AudioSessionManager.deactivate()
        try? context.save()
        partialText = ""
        state = .idle
    }

    /// Chiude con il riepilogo parlato del tutor.
    func wrapUp() {
        guard isActive else { return }
        send(text: "Let's wrap up for today.", pronunciation: nil)
    }

    // MARK: - Turni

    private func userStartedSpeaking() {
        // Barge-in: se parli mentre il tutor parla, il tutor si ferma e ti ascolta.
        if state == .speaking {
            player.stop()
            replyTask?.cancel()
            state = .listening
        }
    }

    private func userFinished(_ turn: SpeechRecognizerService.Turn) {
        guard state == .listening else { return }
        lastPronunciation = turn.pronunciation
        send(text: turn.text, pronunciation: turn.pronunciation)
    }

    private func send(text: String, pronunciation: PronunciationSummary?) {
        guard let client, let session else { return }
        let userTurn = Turn(index: session.turns.count, role: "user", content: text, pronunciation: pronunciation)
        session.turns.append(userTurn)
        partialText = ""
        state = .thinking
        recognizer.reset()

        let history = session.orderedTurns.map {
            ProxyClient.ChatTurn(role: $0.role, content: $0.content, pronunciation: $0.pronunciation)
        }
        let isFirst = session.turns.count == 1
        let started = ContinuousClock.now
        player.begin()
        player.onFirstAudio = { [weak self] in
            guard let self else { return }
            let ms = (ContinuousClock.now - started).components
            latenciesMs.append(Int(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000))
            state = .speaking
        }
        player.onFinished = { [weak self] in
            guard let self, state == .speaking || state == .thinking else { return }
            recognizer.reset()
            state = .listening
        }

        replyTask = Task {
            var reply = ""
            var splitter = SentenceSplitter()
            do {
                for try await event in client.chat(messages: history, weakPoints: isFirst ? weakPoints : [], topic: topic) {
                    switch event {
                    case .speed(let speed):
                        player.speed = speed
                    case .text(let chunk):
                        reply += chunk
                        for sentence in splitter.push(chunk) { player.enqueue(sentence, client: client) }
                    }
                }
                if let rest = splitter.flush() { player.enqueue(rest, client: client) }
                player.endOfStream()
            } catch is CancellationError {
                // interrotto dal barge-in: si tiene la parte già detta
            } catch {
                if reply.isEmpty {
                    session.turns.removeAll { $0 === userTurn }
                    state = .error(error.localizedDescription)
                    return
                }
            }
            if !reply.isEmpty {
                session.turns.append(Turn(index: session.turns.count, role: "assistant", content: reply))
                try? context.save()
            }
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

    // MARK: - Attualità

    func fetchTopics() async throws -> [ProxyClient.Topic] {
        guard let client else { throw ProxyClient.ProxyError.unauthorized }
        return try await client.topics()
    }
}
