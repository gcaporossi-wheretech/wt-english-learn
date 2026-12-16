import Foundation

enum AppConfig {
    /// URL del proxy: l'override dell'utente (Impostazioni) se è valido, altrimenti il valore di build.
    static var proxyBaseURL: URL {
        if let raw = AppSettings.proxyBaseURLOverride, let url = validatedProxyURL(raw) { return url }
        return buildProxyBaseURL
    }

    /// URL del proxy impostato in project.yml (PROXY_BASE_URL) e letto da Info.plist.
    static var buildProxyBaseURL: URL {
        let raw = Bundle.main.object(forInfoDictionaryKey: "ProxyBaseURL") as? String ?? ""
        return URL(string: raw) ?? URL(string: "https://localhost")!
    }

    /// Accetta solo `https://...` o `http://localhost...`; altrimenti nil.
    static func validatedProxyURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              let host = url.host, !host.isEmpty else { return nil }
        if scheme == "https" { return url }
        if scheme == "http", host == "localhost" { return url }
        return nil
    }

    /// Dopo quanto silenzio il turno è finito (modalità mani libere, in auto).
    static let endOfTurnSilence: Duration = .milliseconds(2500)  // default; il valore in uso è AppSettings.endOfTurnSilence
}
