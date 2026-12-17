import Foundation

/// Chiavi UserDefaults: le schermate le usano anche con `@AppStorage(SettingsKey.xxx)`.
enum SettingsKey {
    static let onboardingDone = "onboardingDone"
    static let defaultTopicMode = "defaultTopicMode"          // "voice" | "news"
    static let reminderEnabled = "reminderEnabled"
    static let reminderWeeks = "reminderWeeks"
    static let hapticsEnabled = "hapticsEnabled"
    static let proxyBaseURLOverride = "proxyBaseURLOverride"
    static let reminderSnoozedUntil = "reminderSnoozedUntil"  // secondi dal 1970, "Più tardi" della card promemoria
    static let initialVoiceSpeed = "initialVoiceSpeed"        // "auto" | "normal" | "slow"
    static let turnPauseMs = "turnPauseMs"                    // 1500 | 2500 | 4000
    static let micSensitivity = "micSensitivity"              // "low" | "medium" | "high"
    static let legacyWeakPoints = "weakPoints"
}

/// Impostazioni persistenti (UserDefaults). Il token resta nel Keychain.
enum AppSettings {
    private static var defaults: UserDefaults { .standard }

    /// Da chiamare una volta all'avvio: valori predefiniti (valgono anche per `@AppStorage`).
    static func registerDefaults() {
        defaults.register(defaults: [
            SettingsKey.onboardingDone: false,
            SettingsKey.defaultTopicMode: "voice",
            SettingsKey.reminderEnabled: false,
            SettingsKey.reminderWeeks: 4,
            SettingsKey.hapticsEnabled: true,
            SettingsKey.micSensitivity: "low",
        ])
    }

    static var onboardingDone: Bool {
        get { defaults.bool(forKey: SettingsKey.onboardingDone) }
        set { defaults.set(newValue, forKey: SettingsKey.onboardingDone) }
    }

    static var defaultTopicMode: String {
        get { defaults.string(forKey: SettingsKey.defaultTopicMode) ?? "voice" }
        set { defaults.set(newValue, forKey: SettingsKey.defaultTopicMode) }
    }

    static var reminderEnabled: Bool {
        get { defaults.bool(forKey: SettingsKey.reminderEnabled) }
        set { defaults.set(newValue, forKey: SettingsKey.reminderEnabled) }
    }

    /// Intervallo del promemoria in settimane (2-8, predefinito 4).
    static var reminderWeeks: Int {
        get {
            let v = defaults.integer(forKey: SettingsKey.reminderWeeks)
            return v == 0 ? 4 : min(max(v, 2), 8)
        }
        set { defaults.set(min(max(newValue, 2), 8), forKey: SettingsKey.reminderWeeks) }
    }

    static var hapticsEnabled: Bool {
        get { defaults.object(forKey: SettingsKey.hapticsEnabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: SettingsKey.hapticsEnabled) }
    }

    /// Stringa vuota o nil = si usa il valore di build.
    static var proxyBaseURLOverride: String? {
        get {
            let v = defaults.string(forKey: SettingsKey.proxyBaseURLOverride)
            return (v?.isEmpty ?? true) ? nil : v
        }
        set {
            if let newValue, !newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                defaults.set(newValue, forKey: SettingsKey.proxyBaseURLOverride)
            } else {
                defaults.removeObject(forKey: SettingsKey.proxyBaseURLOverride)
            }
        }
    }

    static var reminderSnoozedUntil: Date? {
        get {
            let v = defaults.double(forKey: SettingsKey.reminderSnoozedUntil)
            return v > 0 ? Date(timeIntervalSince1970: v) : nil
        }
        set {
            if let newValue { defaults.set(newValue.timeIntervalSince1970, forKey: SettingsKey.reminderSnoozedUntil) }
            else { defaults.removeObject(forKey: SettingsKey.reminderSnoozedUntil) }
        }
    }

    /// Velocità della voce nel primo turno scelta dall'utente; nil = automatica (dal profilo del test).
    static var initialVoiceSpeed: SpeechSpeed? {
        let raw: String = defaults.string(forKey: SettingsKey.initialVoiceSpeed) ?? "auto"
        if raw == "slow" { return SpeechSpeed.slow }
        if raw == "normal" { return SpeechSpeed.normal }
        return nil
    }

    /// Silenzio dopo il quale il turno è considerato finito. 1,2 s (il valore iniziale) tagliava chi si
    /// ferma a pensare: il default è 2,5 s e l'utente può scegliere tra tre durate.
    static var endOfTurnSilence: Duration {
        let stored: Int = defaults.integer(forKey: SettingsKey.turnPauseMs)
        let ms: Int = stored == 1500 || stored == 4000 ? stored : 2500
        return Duration.milliseconds(ms)
    }

    /// Sensibilità del microfono: `low` (predefinita) accetta solo voce vicina, `high` lascia passare tutto.
    /// Con cuffie o auricolari il cancello non si usa, qualunque sia il valore (vedi `MicrophoneGate`).
    static var micSensitivity: MicSensitivity {
        get { MicSensitivity(rawValue: defaults.string(forKey: SettingsKey.micSensitivity) ?? "low") ?? .low }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.micSensitivity) }
    }

    /// Vecchio campo libero dei punti deboli (prima del registro).
    static var legacyWeakPoints: [String] {
        defaults.stringArray(forKey: SettingsKey.legacyWeakPoints) ?? []
    }

    static func removeLegacyWeakPoints() {
        defaults.removeObject(forKey: SettingsKey.legacyWeakPoints)
    }
}
