import AVFoundation

/// Sessione audio unica per ascolto e voce del tutor.
/// `.videoChat` attiva la cancellazione dell'eco (il microfono non sente il tutor e il barge-in funziona)
/// ed è tarata per l'altoparlante: con `.voiceChat` il volume era quello basso di una telefonata
/// all'orecchio, insufficiente anche al massimo (prova sul telefono del 16/12/2026).
enum AudioSessionManager {
    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .videoChat,
            options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker, .duckOthers]
        )
        try session.setActive(true)
        // Senza cuffie, auto o Bluetooth l'uscita va forzata sull'altoparlante principale.
        let outputs: [AVAudioSessionPortDescription] = session.currentRoute.outputs
        let onReceiver: Bool = outputs.contains { $0.portType == .builtInReceiver }
        if onReceiver { try? session.overrideOutputAudioPort(.speaker) }
    }

    /// Le linee guida CarPlay chiedono di tenere attiva la sessione solo durante la conversazione.
    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}
