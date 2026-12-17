import AVFoundation

/// Sessione audio unica per ascolto e voce del tutor.
/// `.videoChat` attiva la cancellazione dell'eco (il microfono non sente il tutor e il barge-in funziona)
/// ed è tarata per l'altoparlante: con `.voiceChat` il volume era quello basso di una telefonata
/// all'orecchio, insufficiente anche al massimo (prova sul telefono del 16/12/2026).
/// La selettività (voci e rumori lontani) non sta nel modo della sessione ma nel cancello di livello di
/// `MicrophoneGate`: tornare a `.voiceChat` non si può garantire senza prova sul telefono.
enum AudioSessionManager {
    /// Dove esce l'audio e da dove entra la voce.
    enum RouteKind: Sendable {
        /// Microfono e altoparlante (o ricevitore) del telefono: il microfono può captare anche da lontano.
        case builtInSpeaker
        /// Cuffie, auricolari, Bluetooth, auto, AirPlay, USB: il microfono è già vicino alla bocca.
        case headset
    }

    /// Rotta corrente. Qualunque porta esterna, in uscita o in ingresso, vale `.headset`.
    static func currentRouteKind() -> RouteKind {
        let route: AVAudioSessionRouteDescription = AVAudioSession.sharedInstance().currentRoute
        let internalOutputs: [AVAudioSession.Port] = [.builtInSpeaker, .builtInReceiver]
        let externalOut: Bool = route.outputs.contains { !internalOutputs.contains($0.portType) }
        let externalIn: Bool = route.inputs.contains { $0.portType != .builtInMic }
        return externalOut || externalIn ? .headset : .builtInSpeaker
    }

    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .videoChat,
            options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker, .duckOthers]
        )
        try session.setActive(true)
        // Senza cuffie, auto o Bluetooth l'uscita va forzata sull'altoparlante principale.
        forceSpeakerIfOnReceiver()
    }

    /// Senza cuffie l'uscita va sull'altoparlante principale, non sul ricevitore dell'orecchio.
    static func forceSpeakerIfOnReceiver() {
        let session = AVAudioSession.sharedInstance()
        let outputs: [AVAudioSessionPortDescription] = session.currentRoute.outputs
        let onReceiver: Bool = outputs.contains { $0.portType == .builtInReceiver }
        if onReceiver { try? session.overrideOutputAudioPort(.speaker) }
    }

    /// Con il microfono del telefono preferisce quello inferiore (o frontale) con pattern cardioide, che
    /// favorisce la voce davanti e attenua i lati, quando il dispositivo li offre. Non fa fallire nulla.
    static func preferNearFieldMicrophone() {
        let session = AVAudioSession.sharedInstance()
        guard let input = session.currentRoute.inputs.first, input.portType == .builtInMic,
              let sources = input.dataSources, !sources.isEmpty else { return }
        let source: AVAudioSessionDataSourceDescription? =
            sources.first { $0.orientation == AVAudioSession.Orientation.bottom }
            ?? sources.first { $0.orientation == AVAudioSession.Orientation.front }
        guard let source else { return }
        if let patterns = source.supportedPolarPatterns, patterns.contains(.cardioid) {
            try? source.setPreferredPolarPattern(.cardioid)
        }
        try? input.setPreferredDataSource(source)
    }

    /// Le linee guida CarPlay chiedono di tenere attiva la sessione solo durante la conversazione.
    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}
