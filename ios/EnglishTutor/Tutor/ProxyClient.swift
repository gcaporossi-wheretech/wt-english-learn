import AVFoundation
import Foundation

/// Client del proxy su App Runner. Le chiavi (Anthropic, Azure Speech) restano nel proxy:
/// l'app ha solo l'APP_TOKEN nel Keychain e riceve token Azure da 10 minuti.
struct ProxyClient: Sendable {
    struct ChatTurn: Encodable, Sendable {
        let role: String
        let content: String
        let pronunciation: PronunciationSummary?
    }

    struct Topic: Codable, Sendable, Hashable, Identifiable {
        let area: String
        let title: String
        let summary: String
        let opener: String
        let source: String?
        var id: String { title }
    }

    struct SpeechToken: Decodable, Sendable { let token: String; let region: String }

    enum ProxyError: LocalizedError {
        case unauthorized, http(Int), server(String)
        var errorDescription: String? {
            switch self {
            case .unauthorized: "Token di accesso non valido: controlla le impostazioni."
            case .http(let code): "Errore del proxy (\(code))."
            case .server(let message): message
            }
        }
    }

    let baseURL: URL
    let token: String

    private func request(_ path: String) -> URLRequest {
        var req = URLRequest(url: baseURL.appending(path: path))
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    private func request<Body: Encodable>(_ path: String, post body: Body) throws -> URLRequest {
        var req = request(path)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return req
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 { throw ProxyError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw ProxyError.http(http.statusCode) }
    }

    func speechToken() async throws -> SpeechToken {
        let (data, response) = try await URLSession.shared.data(for: request("api/speech-token"))
        try check(response)
        return try JSONDecoder().decode(SpeechToken.self, from: data)
    }

    func topics() async throws -> [Topic] {
        struct Wrapper: Decodable { let topics: [Topic] }
        let (data, response) = try await URLSession.shared.data(for: request("api/topics"))
        try check(response)
        return try JSONDecoder().decode(Wrapper.self, from: data).topics
    }

    /// Audio mp3 di una frase (voce neurale Azure Speech, sintetizzata dal proxy). nil se il TTS non è configurato.
    func tts(_ text: String, speed: SpeechSpeed = .normal) async throws -> Data? {
        struct Body: Encodable { let text: String; let speed: SpeechSpeed }
        let (data, response) = try await URLSession.shared.data(for: request("api/tts", post: Body(text: text, speed: speed)))
        if (response as? HTTPURLResponse)?.statusCode == 501 { return nil }
        try check(response)
        return data
    }

    /// Risposta del tutor in streaming (SSE): pezzi di testo man mano che arrivano, più l'eventuale
    /// cambio di velocità chiesto dall'utente ("slower, please"), che il proxy toglie dal testo.
    func chat(messages: [ChatTurn], weakPoints: [String], topic: Topic?) -> AsyncThrowingStream<ChatEvent, Error> {
        struct Body: Encodable { let messages: [ChatTurn]; let weakPoints: [String]; let topic: Topic? }
        struct Event: Decodable { let type: String; let text: String?; let value: String?; let error: String? }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let req = try request("api/chat", post: Body(messages: messages, weakPoints: weakPoints, topic: topic))
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    try check(response)
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let evt = try? JSONDecoder().decode(Event.self, from: Data(payload.utf8)) else { continue }
                        switch evt.type {
                        case "text": if let t = evt.text { continuation.yield(.text(t)) }
                        case "speed": if let v = evt.value.flatMap(SpeechSpeed.init(rawValue:)) { continuation.yield(.speed(v)) }
                        case "error": throw ProxyError.server(evt.error ?? "Errore del tutor")
                        default: break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

enum SpeechSpeed: String, Codable, Sendable {
    case slow, normal, fast

    /// Velocità della voce di sistema (AVSpeechUtterance) quando il TTS del proxy non c'è.
    var systemRate: Float {
        switch self {
        case .slow: AVSpeechUtteranceDefaultSpeechRate * 0.8
        case .normal: AVSpeechUtteranceDefaultSpeechRate
        case .fast: AVSpeechUtteranceDefaultSpeechRate * 1.1
        }
    }
}

enum ChatEvent: Sendable {
    case text(String)
    case speed(SpeechSpeed)
}
