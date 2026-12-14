import Foundation

enum AppConfig {
    /// URL del proxy su App Runner, impostato in project.yml (PROXY_BASE_URL) e letto da Info.plist.
    static var proxyBaseURL: URL {
        let raw = Bundle.main.object(forInfoDictionaryKey: "ProxyBaseURL") as? String ?? ""
        return URL(string: raw) ?? URL(string: "https://localhost")!
    }

    /// Dopo quanto silenzio il turno è finito (modalità mani libere, in auto).
    static let endOfTurnSilence: Duration = .milliseconds(1200)
}
