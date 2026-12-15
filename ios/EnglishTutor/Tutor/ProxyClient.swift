import AVFoundation
import Foundation

/// Errori tipizzati del proxy e dell'app, con messaggi in italiano (docs/contratti.md §1.1).
enum ProxyError: LocalizedError, Sendable, Equatable {
    case unauthorized
    case tokenMissing
    case microphoneDenied
    case offline
    case timeout
    case invalidResponse
    /// Risposta d'errore del proxy: HTTP, `code` del contratto e messaggio (già in italiano).
    case api(status: Int, code: String, message: String)
    case http(Int)
    case server(String)

    /// Come la UI deve reagire (tabella degli stati trasversali di ux-ui §4).
    enum Kind: Sendable, Equatable {
        case offline            // "Non riesco a raggiungere il tutor" + Riprova
        case unauthorized       // "Token non valido" + Apri impostazioni
        case tokenMissing       // "Manca il token" + Apri impostazioni
        case microphoneDenied   // "Microfono disattivato" + Apri Impostazioni di iOS
        case tooShort           // sessione troppo breve, nessun ritentativo
        case rateLimited        // riprova dopo 60 s
        case notConfigured      // voce/STT di sistema, o sezione saltata
        case retryable          // 5xx: "Riprova"
        case invalid            // errore tecnico, non si ritenta
    }

    var kind: Kind {
        switch self {
        case .unauthorized: .unauthorized
        case .tokenMissing: .tokenMissing
        case .microphoneDenied: .microphoneDenied
        case .offline: .offline
        case .timeout, .invalidResponse: .retryable
        case .http(let status): status >= 500 ? .retryable : .invalid
        case .server: .retryable
        case .api(let status, let code, _):
            switch code {
            case "unauthorized": .unauthorized
            case "too_short": .tooShort
            case "rate_limited": .rateLimited
            case "not_configured", "voice_not_supported": .notConfigured
            case "invalid_request", "invalid_voice", "not_found", "payload_too_large": .invalid
            default: status >= 500 ? .retryable : .invalid
            }
        }
    }

    /// Codice del contratto (`too_short`, `rate_limited`, ...) se l'errore viene dal proxy.
    var code: String? {
        if case .api(_, let code, _) = self { return code }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Token di accesso non valido: controlla le impostazioni."
        case .tokenMissing: "Manca il token di accesso: impostalo nelle impostazioni."
        case .microphoneDenied: "Il microfono è disattivato. Senza non posso ascoltarti."
        case .offline: "Non riesco a raggiungere il tutor. Controlla la connessione e riprova."
        case .timeout: "Il tutor ci sta mettendo troppo. Riprova."
        case .invalidResponse: "Risposta del proxy non valida. Riprova."
        case .http(let status): "Errore del proxy (\(status))."
        case .server(let message): message
        case .api(_, let code, let message):
            switch code {
            case "too_short": "Sessione troppo breve per un riepilogo."
            case "rate_limited": "Troppe richieste: riprova tra un minuto."
            case "not_configured": "Il servizio non è configurato sul server."
            case "voice_not_supported": "Il server non supporta le voci del test."
            case "upstream_error", "refused", "output_truncated", "bad_output", "overloaded", "timeout":
                message.isEmpty ? "Il tutor non è riuscito a rispondere. Riprova." : message
            default: message.isEmpty ? "Errore del proxy (\(code))." : message
            }
        }
    }

    /// Traduce un errore qualsiasi (URLError compresi) in `ProxyError`. Non va usato per `CancellationError`.
    static func from(_ error: Error) -> ProxyError {
        if let e = error as? ProxyError { return e }
        if let e = error as? URLError {
            switch e.code {
            case .timedOut: return .timeout
            case .notConnectedToInternet, .cannotConnectToHost, .networkConnectionLost,
                 .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
                return .offline
            default: return .server(e.localizedDescription)
            }
        }
        return .server(error.localizedDescription)
    }
}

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

        /// Argomento scritto dall'utente (docs/contratti.md §2.2).
        static func own(_ title: String) -> Topic {
            Topic(area: "Own topic", title: String(title.prefix(120)), summary: "", opener: "", source: nil)
        }
        var isOwn: Bool { area == "Own topic" }
    }

    struct SpeechToken: Decodable, Sendable { let token: String; let region: String }

    let baseURL: URL
    let token: String

    /// Client con il token del Keychain e l'URL corrente; nil se manca il token.
    static var current: ProxyClient? {
        guard let token = Keychain.get("appToken"), !token.isEmpty else { return nil }
        return ProxyClient(baseURL: AppConfig.proxyBaseURL, token: token)
    }

    // MARK: - Richieste

    private func request(_ path: String, timeout: TimeInterval = 60) -> URLRequest {
        var req = URLRequest(url: baseURL.appending(path: path))
        req.timeoutInterval = timeout
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    private func request<Body: Encodable>(_ path: String, post body: Body, timeout: TimeInterval = 60) throws -> URLRequest {
        var req = request(path, timeout: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return req
    }

    private struct ErrorBody: Decodable { let error: String?; let code: String? }

    private static func makeError(status: Int, body: Data) -> ProxyError {
        let parsed = try? JSONDecoder().decode(ErrorBody.self, from: body)
        if status == 401 { return .unauthorized }
        guard let parsed, parsed.error != nil || parsed.code != nil else { return .http(status) }
        return .api(status: status, code: parsed.code ?? "http_\(status)", message: parsed.error ?? "")
    }

    private func perform(_ req: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { throw ProxyError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw Self.makeError(status: http.statusCode, body: data) }
            return data
        } catch let error as ProxyError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw ProxyError.from(error)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ProxyError.invalidResponse }
    }

    // MARK: - Endpoint semplici

    /// Verifica del token e capacità del server (`GET /api/ping`).
    func ping() async throws -> PingResponse {
        try decode(PingResponse.self, from: try await perform(request("api/ping", timeout: 15)))
    }

    /// Onboarding e Impostazioni: "Verifica connessione".
    func verify() async throws -> PingResponse { try await ping() }

    func speechToken() async throws -> SpeechToken {
        try decode(SpeechToken.self, from: try await perform(request("api/speech-token", timeout: 20)))
    }

    func topics() async throws -> [Topic] {
        struct Wrapper: Decodable { let topics: [Topic] }
        return try decode(Wrapper.self, from: try await perform(request("api/topics", timeout: 90))).topics
    }

    /// Audio mp3 di una frase (voce neurale Azure Speech, sintetizzata dal proxy). nil se il TTS non è configurato.
    /// Con `voice` fuori dal supporto del server lancia `ProxyError.api(code: "voice_not_supported")`.
    func tts(_ text: String, speed: SpeechSpeed = .normal, voice: String? = nil) async throws -> Data? {
        struct Body: Encodable { let text: String; let speed: SpeechSpeed; let voice: String? }
        let req = try request("api/tts", post: Body(text: text, speed: speed, voice: voice))
        do {
            return try await perform(req)
        } catch ProxyError.api(let status, let code, _) where status == 501 && code != "voice_not_supported" {
            return nil
        }
    }

    // MARK: - Analisi e test (JSON singolo, fino a 125 s)

    func analyze(_ body: AnalyzeRequest) async throws -> AnalyzeResponse {
        try decode(AnalyzeResponse.self, from: try await perform(request("api/analyze", post: body, timeout: 125)))
    }

    func assess(_ body: AssessRequest) async throws -> AssessResponse {
        try decode(AssessResponse.self, from: try await perform(request("api/assess", post: body, timeout: 125)))
    }

    func assessmentForms() async throws -> FormsListResponse {
        try decode(FormsListResponse.self, from: try await perform(request("api/assessment/forms", timeout: 30)))
    }

    /// JSON grezzo di una forma: lo si salva in cache così com'è e poi si decodifica.
    func assessmentFormData(_ formId: String) async throws -> Data {
        try await perform(request("api/assessment/forms/\(formId)", timeout: 30))
    }

    // MARK: - Streaming (SSE)

    /// Risposta del tutor in streaming (SSE): pezzi di testo man mano che arrivano, più l'eventuale
    /// cambio di velocità, che il proxy toglie dal testo. `weakPoints`, `topic` e `levelProfile` vanno
    /// mandati identici a ogni turno della sessione (cache del prompt).
    func chat(messages: [ChatTurn], weakPoints: [String], topic: Topic?, levelProfile: LevelProfile?) -> AsyncThrowingStream<ChatEvent, Error> {
        struct Body: Encodable, Sendable {
            let messages: [ChatTurn]
            let weakPoints: [String]
            let topic: Topic?
            let levelProfile: LevelProfile?
        }
        return stream("api/chat", body: Body(messages: messages, weakPoints: weakPoints, topic: topic, levelProfile: levelProfile))
    }

    /// Esercizio a voce: stessi eventi della chat, più `.end` quando il tutor chiude l'esercizio.
    func exercise(messages: [ChatTurn], exercise: ExerciseSpec, levelProfile: LevelProfile?) -> AsyncThrowingStream<ChatEvent, Error> {
        struct Body: Encodable, Sendable {
            let messages: [ChatTurn]
            let exercise: ExerciseSpec
            let levelProfile: LevelProfile?
        }
        return stream("api/exercise", body: Body(messages: messages, exercise: exercise, levelProfile: levelProfile))
    }

    private struct SSEEvent: Decodable {
        let type: String
        let text: String?
        let value: String?
        let error: String?
        let code: String?
    }

    private func stream<Body: Encodable & Sendable>(_ path: String, body: Body) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let req = try request(path, post: body)
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else { throw ProxyError.invalidResponse }
                    if !(200..<300).contains(http.statusCode) {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 4096 { break }
                        }
                        throw Self.makeError(status: http.statusCode, body: data)
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let evt = try? JSONDecoder().decode(SSEEvent.self, from: Data(payload.utf8)) else { continue }
                        switch evt.type {
                        case "text": if let t = evt.text { continuation.yield(.text(t)) }
                        case "speed": if let v = evt.value.flatMap(SpeechSpeed.init(rawValue:)) { continuation.yield(.speed(v)) }
                        case "end": continuation.yield(.end)
                        case "error":
                            throw ProxyError.api(status: 0, code: evt.code ?? "stream_error", message: evt.error ?? "Errore del tutor")
                        default: break  // gli eventi sconosciuti si ignorano (contratto §14.4)
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    if (error as? URLError)?.code == .cancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: ProxyError.from(error))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Storia della conversazione

    /// Prepara i turni per `/api/chat` e `/api/exercise`: unisce i turni consecutivi dello stesso ruolo
    /// (capita dopo una pausa o un barge-in senza risposta), accorcia a 4000 caratteri, tiene gli ultimi 200
    /// e fa iniziare con un turno utente.
    static func prepareHistory(_ turns: [ChatTurn]) -> [ChatTurn] {
        var merged: [ChatTurn] = []
        for turn in turns {
            if let last = merged.last, last.role == turn.role {
                merged[merged.count - 1] = ChatTurn(
                    role: turn.role,
                    content: last.content + " " + turn.content,
                    pronunciation: turn.pronunciation ?? last.pronunciation
                )
            } else {
                merged.append(turn)
            }
        }
        var trimmed = merged.suffix(200).map {
            ChatTurn(role: $0.role, content: String($0.content.prefix(4000)), pronunciation: $0.role == "user" ? $0.pronunciation : nil)
        }
        while let first = trimmed.first, first.role != "user" { trimmed.removeFirst() }
        return trimmed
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
    /// Solo su `/api/exercise`: il tutor ha chiuso l'esercizio (dopo l'ultimo `text`).
    case end
}
