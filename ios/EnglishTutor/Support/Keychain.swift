import Foundation
import Security

/// Token di accesso al proxy (APP_TOKEN) nel Keychain: mai nel codice né in UserDefaults.
enum Keychain {
    private static let service = "it.wheretech.englishlearn"

    static func get(_ key: String) -> String? {
        // Prove automatiche nel simulatore: l'app non è firmata e il Keychain rifiuta la scrittura,
        // quindi il token passato con -uiTestToken si legge direttamente dagli argomenti di lancio.
        if key == "appToken" {
            let arguments: [String] = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-uiTestToken"), index + 1 < arguments.count,
               !arguments[index + 1].isEmpty {
                return arguments[index + 1]
            }
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
