import AVFoundation

/// Sessione audio unica per ascolto e voce del tutor.
/// `.voiceChat` attiva la cancellazione dell'eco, così il microfono non sente il tutor e il barge-in funziona.
enum AudioSessionManager {
    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker, .duckOthers]
        )
        try session.setActive(true)
    }

    /// Le linee guida CarPlay chiedono di tenere attiva la sessione solo durante la conversazione.
    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}
