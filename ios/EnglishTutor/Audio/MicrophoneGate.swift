import AVFoundation
import Foundation
import MicrosoftCognitiveServicesSpeech

/// Sensibilità del microfono (impostazione `micSensitivity`).
/// - `low`: solo voce vicina (altoparlante del telefono, ambienti rumorosi). Predefinita.
/// - `medium`: voce a distanza di braccio, qualche rumore in più.
/// - `high`: nessun cancello, tutto passa (comportamento di prima: microfono aperto direttamente da Azure).
enum MicSensitivity: String, Sendable {
    case low, medium, high
}

/// Tutte le costanti di taratura del cancello, in un punto solo. Livelli in dBFS misurati dopo il voice
/// processing di sistema con il controllo automatico del guadagno spento: il parlato a 30-50 cm sta
/// indicativamente tra -35 e -20 dBFS, una voce a qualche metro 15-20 dB sotto. Da tarare dopo la prova
/// sul telefono (vedi `ARCHITETTURA.md`, "Microfono e cancello").
enum MicGateTuning {
    /// Soglia assoluta di apertura per `low`: sopra la voce lontana (circa -50/-55), sotto la voce vicina.
    static let lowOpenDb: Float = -38
    /// Soglia assoluta di apertura per `medium`.
    static let mediumOpenDb: Float = -46
    /// Margine sul rumore di fondo misurato: soglia = max(assoluta, rumore + margine).
    static let lowNoiseMarginDb: Float = 12
    static let mediumNoiseMarginDb: Float = 9
    /// Isteresi: il cancello si richiude (inizia la tenuta) sotto soglia di apertura meno questo valore.
    static let hysteresisDb: Float = 4
    /// Tenuta: il cancello resta aperto per questo tempo dopo l'ultimo buffer sopra la soglia di chiusura.
    static let holdSeconds: Double = 0.35
    /// Audio precedente all'apertura, mandato ad Azure insieme al primo buffer per non mangiare l'attacco.
    static let preRollSeconds: Double = 0.2
    /// Mentre il tutor parla dall'altoparlante, l'eco residua può arrivare al microfono: soglia più alta.
    static let playbackExtraDb: Float = 6
    /// Rumore di fondo: valore iniziale, limite massimo (un rumore forte non deve alzare la soglia oltre la
    /// voce) e costanti di tempo di discesa (veloce) e salita (lenta).
    static let noiseFloorInitialDb: Float = -75
    static let noiseFloorMaxDb: Float = -45
    static let noiseFloorMinDb: Float = -90
    static let noiseFloorFallSeconds: Double = 0.3
    static let noiseFloorRiseSeconds: Double = 3.0
    /// Scala dell'indicatore di livello 0...1.
    static let meterMinDb: Float = -60
    static let meterMaxDb: Float = -20
    /// Se entro questo tempo dall'avvio non arriva nessun buffer, il percorso con cancello è considerato guasto.
    static let noAudioWatchdogSeconds: Double = 1.5
    /// Barge-in dall'altoparlante: cancello aperto in modo continuo almeno per questo tempo e parole minime.
    static let bargeInMinOpenSeconds: Double = 0.4
    static let bargeInMinWords: Int = 2

    static func openDb(for s: MicSensitivity) -> Float { s == .low ? lowOpenDb : mediumOpenDb }
    static func noiseMarginDb(for s: MicSensitivity) -> Float { s == .low ? lowNoiseMarginDb : mediumNoiseMarginDb }
}

/// Cattura il microfono con `AVAudioEngine` e voice processing di sistema (cancellazione dell'eco per usare
/// l'altoparlante, soppressione del rumore, controllo automatico del guadagno spento), converte in PCM
/// 16 kHz 16 bit mono e lo passa ad Azure con uno stream push. Un cancello di livello (con isteresi, tenuta e
/// pre-roll) lascia passare l'audio solo quando il livello supera una soglia adattiva; altrimenti ad Azure
/// arrivano zeri, così il flusso resta continuo e i suoi timer funzionano.
///
/// Il tap gira su un thread audio in tempo reale: lo stato condiviso è protetto da `lock`, niente è
/// legato al MainActor. Un solo gate attivo alla volta (`active`).
final class MicrophoneGate: @unchecked Sendable {
    enum FailureKind: Sendable {
        /// L'engine si è fermato (cambio di rotta, interruzione): si può ritentare.
        case engineStopped
        /// Nessun audio utilizzabile: il percorso con cancello non funziona su questo dispositivo.
        case noAudio
    }

    private enum GateError: Error { case noInput, noStream, noConverter }

    struct Snapshot {
        /// Livello 0...1 (scala `MicGateTuning.meterMinDb...meterMaxDb`).
        let level: Double
        let isOpen: Bool
        /// Secondi da cui il cancello è aperto senza interruzioni (0 se chiuso).
        let openSeconds: Double
    }

    // MARK: Registro dell'unico gate attivo

    private static let activeLock = NSLock()
    nonisolated(unsafe) private static var active: MicrophoneGate?

    /// Vero se il cancello va usato ora: sensibilità diversa da `high` e microfono/altoparlante del telefono
    /// (con cuffie, auricolari, Bluetooth o auto il microfono è già vicino alla bocca). Mai nel simulatore.
    static func isWanted() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return AppSettings.micSensitivity != .high && AudioSessionManager.currentRouteKind() == .builtInSpeaker
        #endif
    }

    /// Avvia la cattura. Ritorna nil (e registra il motivo) se qualcosa fallisce: chi chiama ripiega su
    /// `SPXAudioConfiguration()`. La sessione audio deve essere già attiva.
    static func start(
        sensitivity: MicSensitivity,
        onFailure: @escaping @Sendable (FailureKind) -> Void
    ) -> (gate: MicrophoneGate, audioConfig: SPXAudioConfiguration)? {
        activeLock.lock()
        let previous: MicrophoneGate? = active
        active = nil
        activeLock.unlock()
        previous?.stop()

        let gate = MicrophoneGate(sensitivity: sensitivity, onFailure: onFailure)
        do {
            let config: SPXAudioConfiguration = try gate.begin()
            activeLock.lock()
            active = gate
            activeLock.unlock()
            UITestOptions.log("microfono con cancello avviato, sensibilita=" + sensitivity.rawValue)
            return (gate, config)
        } catch {
            gate.stop()
            UITestOptions.log("cancello microfono non disponibile, ripiego: " + String(describing: error))
            return nil
        }
    }

    // MARK: Stato

    private let sensitivity: MicSensitivity
    private let onFailure: @Sendable (FailureKind) -> Void
    private let lock = NSLock()

    // Protetti da `lock`.
    private var stopped = false
    private var failed = false
    private var buffersReceived = 0
    private var gateOpen = false
    private var openSince: TimeInterval = 0
    private var holdLeft: Double = 0
    private var noiseFloorDb: Float = MicGateTuning.noiseFloorInitialDb
    private var levelDb: Float = -120
    private var tutorSpeaking = false
    private var preRoll: [Data] = []
    private var preRollBytes = 0
    private var converter: AVAudioConverter?
    private var converterRate: Double = 0
    private var monoBuffer: AVAudioPCMBuffer?
    private var outBuffer: AVAudioPCMBuffer?
    private let feed = ConverterFeed()
    private var stream: SPXPushAudioInputStream?

    // Usati solo da start/stop (MainActor o chi chiama), mai dal thread audio.
    private var engine: AVAudioEngine?
    private var configObserver: NSObjectProtocol?

    private let outFormat: AVAudioFormat? = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)
    /// Byte al secondo del flusso verso Azure (16 kHz, 16 bit, mono).
    private static let bytesPerSecond: Int = 32_000

    private init(sensitivity: MicSensitivity, onFailure: @escaping @Sendable (FailureKind) -> Void) {
        self.sensitivity = sensitivity
        self.onFailure = onFailure
    }

    /// Contenitore del buffer che il convertitore consuma una volta sola per chiamata.
    private final class ConverterFeed: @unchecked Sendable {
        var buffer: AVAudioPCMBuffer?
        var consumed = false
    }

    // MARK: Avvio e arresto

    private func begin() throws -> SPXAudioConfiguration {
        guard outFormat != nil else { throw GateError.noConverter }
        let pushStream: SPXPushAudioInputStream? = SPXPushAudioInputStream() // formato predefinito: PCM 16 kHz 16 bit mono
        guard let pushStream else { throw GateError.noStream }
        let audioConfig: SPXAudioConfiguration? = SPXAudioConfiguration(streamInput: pushStream)
        guard let audioConfig else { throw GateError.noStream }

        AudioSessionManager.preferNearFieldMicrophone()

        let engine = AVAudioEngine()
        let input: AVAudioInputNode = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        input.isVoiceProcessingBypassed = false
        // L'AGC alza proprio le voci lontane.
        input.isVoiceProcessingAGCEnabled = false
        // Il voice processing abbassa gli altri audio, anche la voce del tutor (AVAudioPlayer): ducking al minimo.
        var ducking: AVAudioVoiceProcessingOtherAudioDuckingConfiguration = input.voiceProcessingOtherAudioDuckingConfiguration
        ducking.duckingLevel = .min
        input.voiceProcessingOtherAudioDuckingConfiguration = ducking

        let format: AVAudioFormat = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw GateError.noInput }

        lock.lock()
        stream = pushStream
        lock.unlock()

        // @Sendable: il blocco gira su un thread audio in tempo reale, non sul MainActor.
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { @Sendable [weak self] buffer, _ in
            self?.handle(buffer)
        }
        self.engine = engine
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            self.engine = nil
            throw error
        }
        // Il voice processing può aver spostato l'uscita sul ricevitore.
        AudioSessionManager.forceSpeakerIfOnReceiver()

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { @Sendable [weak self] _ in
            self?.report(.engineStopped)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + MicGateTuning.noAudioWatchdogSeconds) { @Sendable [weak self] in
            guard let self else { return }
            lock.lock()
            let silent: Bool = !stopped && buffersReceived == 0
            lock.unlock()
            if silent { report(.noAudio) }
        }
        return audioConfig
    }

    /// Ferma tutto: tap, engine, stream. Idempotente. Va chiamato in ogni percorso di chiusura.
    func stop() {
        lock.lock()
        let wasStopped: Bool = stopped
        stopped = true
        lock.unlock()
        if wasStopped { return }

        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil

        lock.lock()
        stream?.close()
        stream = nil
        converter = nil
        monoBuffer = nil
        outBuffer = nil
        preRoll = []
        lock.unlock()

        MicrophoneGate.activeLock.lock()
        if MicrophoneGate.active === self { MicrophoneGate.active = nil }
        MicrophoneGate.activeLock.unlock()
    }

    private func report(_ kind: FailureKind) {
        lock.lock()
        let already: Bool = stopped || failed
        if !already { failed = true }
        lock.unlock()
        if !already { onFailure(kind) }
    }

    // MARK: Lettura dallo stato (MainActor)

    var snapshot: Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let range: Float = MicGateTuning.meterMaxDb - MicGateTuning.meterMinDb
        let norm: Float = min(1, max(0, (levelDb - MicGateTuning.meterMinDb) / range))
        let seconds: Double = gateOpen ? max(0, ProcessInfo.processInfo.systemUptime - openSince) : 0
        return Snapshot(level: Double(norm), isOpen: gateOpen, openSeconds: seconds)
    }

    /// Il tutor sta parlando: soglia più alta per non captare la sua eco.
    func setTutorSpeaking(_ speaking: Bool) {
        lock.lock()
        tutorSpeaking = speaking
        lock.unlock()
    }

    // MARK: Thread audio

    private func handle(_ buffer: AVAudioPCMBuffer) {
        if let kind = process(buffer) { report(kind) }
    }

    /// Elabora un buffer del microfono. Ritorna un guasto da segnalare (fuori dal lock), altrimenti nil.
    private func process(_ buffer: AVAudioPCMBuffer) -> FailureKind? {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, let stream, let outFormat else { return nil }
        buffersReceived += 1

        let frames: Int = Int(buffer.frameLength)
        guard frames > 0 else { return nil }
        guard let channels = buffer.floatChannelData else { return .noAudio }
        let rate: Double = buffer.format.sampleRate
        guard rate > 0 else { return .noAudio }

        // Primo canale in un buffer mono (il voice processing può riportare più canali), riusato tra i buffer.
        if monoBuffer == nil || converterRate != rate || Int(monoBuffer?.frameCapacity ?? 0) < frames {
            let capacity: AVAudioFrameCount = AVAudioFrameCount(max(frames, 2048))
            guard let monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
                  let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: capacity),
                  let conv = AVAudioConverter(from: monoFormat, to: outFormat) else { return .noAudio }
            conv.primeMethod = .none
            let outCapacity: AVAudioFrameCount = AVAudioFrameCount(Double(capacity) * 16_000 / rate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: outCapacity) else { return .noAudio }
            monoBuffer = mono
            outBuffer = out
            converter = conv
            converterRate = rate
        }
        guard let mono = monoBuffer, let out = outBuffer, let converter, let monoData = mono.floatChannelData else { return .noAudio }
        let src: UnsafeMutablePointer<Float> = channels[0]
        let dst: UnsafeMutablePointer<Float> = monoData[0]
        dst.update(from: src, count: frames)
        mono.frameLength = AVAudioFrameCount(frames)

        // Livello RMS in dBFS.
        var sum: Float = 0
        for i in 0..<frames { let v: Float = src[i]; sum += v * v }
        let rms: Float = (sum / Float(frames)).squareRoot()
        let level: Float = 20 * log10(max(rms, 1e-7))
        levelDb = level

        // Conversione in 16 kHz Int16 mono.
        out.frameLength = 0
        feed.buffer = mono
        feed.consumed = false
        var convError: NSError?
        let feedRef: ConverterFeed = feed
        let status: AVAudioConverterOutputStatus = converter.convert(to: out, error: &convError) { _, inputStatus in
            if feedRef.consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            feedRef.consumed = true
            inputStatus.pointee = .haveData
            return feedRef.buffer
        }
        feed.buffer = nil
        guard status != .error, let samples = out.int16ChannelData, out.frameLength > 0 else {
            return status == .error ? .noAudio : nil
        }
        let chunk = Data(bytes: samples[0], count: Int(out.frameLength) * 2)

        let dt: Double = Double(frames) / rate
        updateGate(level: level, dt: dt)

        if gateOpen {
            if !preRoll.isEmpty {
                for old in preRoll { stream.write(old) }
                preRoll = []
                preRollBytes = 0
            }
            stream.write(chunk)
        } else {
            // Zeri della stessa durata: il flusso verso Azure resta continuo.
            stream.write(Data(count: chunk.count))
            preRoll.append(chunk)
            preRollBytes += chunk.count
            let maxBytes: Int = Int(MicGateTuning.preRollSeconds * Double(MicrophoneGate.bytesPerSecond))
            while preRollBytes > maxBytes, preRoll.count > 1 {
                preRollBytes -= preRoll.removeFirst().count
            }
        }
        return nil
    }

    /// Macchina a stati del cancello (da chiamare con `lock` preso).
    private func updateGate(level: Float, dt: Double) {
        if sensitivity == .high {
            if !gateOpen { gateOpen = true; openSince = ProcessInfo.processInfo.systemUptime }
            return
        }
        let base: Float = MicGateTuning.openDb(for: sensitivity) + (tutorSpeaking ? MicGateTuning.playbackExtraDb : 0)
        let openDb: Float = max(base, noiseFloorDb + MicGateTuning.noiseMarginDb(for: sensitivity))
        let closeDb: Float = openDb - MicGateTuning.hysteresisDb

        if level >= openDb {
            if !gateOpen { gateOpen = true; openSince = ProcessInfo.processInfo.systemUptime }
            holdLeft = MicGateTuning.holdSeconds
        } else if gateOpen {
            if level >= closeDb {
                holdLeft = MicGateTuning.holdSeconds
            } else {
                holdLeft -= dt
                if holdLeft <= 0 { gateOpen = false }
            }
        }

        // Il rumore di fondo si misura solo a cancello chiuso: scende in fretta, sale piano.
        if !gateOpen {
            let tau: Double = level < noiseFloorDb ? MicGateTuning.noiseFloorFallSeconds : MicGateTuning.noiseFloorRiseSeconds
            let alpha: Float = Float(1 - exp(-dt / tau))
            noiseFloorDb += (level - noiseFloorDb) * alpha
            noiseFloorDb = min(max(noiseFloorDb, MicGateTuning.noiseFloorMinDb), MicGateTuning.noiseFloorMaxDb)
        }
    }
}
