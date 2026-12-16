import Foundation

/// Conversioni del test (didattica §5.3): ciò che l'app può calcolare con le misure Azure e le risposte chiuse.
/// Un cambio di soglie o tabelle richiede di incrementare `version` e `RUBRIC_VERSION` del backend (contratti §14.10).
enum AssessmentScoring {
    /// 2 (ENGL-22): brani d'ascolto A2-B2+ a velocità ridotta, nuova tabella W/O. I test con una versione diversa
    /// non contano come baseline né per la taratura del rumore (`AssessmentAnalytics.isCurrent`).
    static let version = "2"

    /// Scala didattica §5.1: A2 = 1,0 ... C2 = 5,0 (non quella di ux-ui §3).
    static let levels = ["A2", "A2+", "B1", "B1+", "B2", "B2+", "C1", "C1+", "C2"]

    /// Pesi dei brani d'ascolto, dal più facile al più difficile (A2, B1, B1+, B2, B2+).
    static let listeningWeights: [Double] = [1, 1, 1.25, 1.5, 1.75]

    // MARK: Livelli e valori

    static func value(forLevel level: String) -> Double? {
        levels.firstIndex(of: level).map { 1.0 + 0.5 * Double($0) }
    }

    /// Livello per un valore numerico, arrotondato al mezzo livello più vicino.
    static func level(forValue value: Double) -> String {
        let idx = Int(((value - 1.0) / 0.5).rounded())
        return levels[min(max(idx, 0), levels.count - 1)]
    }

    private static func index(_ x: Double, thresholds: [Double]) -> Int {
        thresholds.filter { x >= $0 }.count
    }

    /// P (pronuncia e fluenza Azure) -> livello.
    static func level(forPronunciationIndex p: Double) -> String {
        levels[index(p, thresholds: [60, 65, 70, 75, 80, 85, 90, 94])]
    }

    /// Soglie W/O (didattica §5.3): A2 sotto 0,43, poi 0,43, 0,50, 0,60, 0,71, 0,82, 0,90 (C1, il massimo: i brani arrivano a B2+).
    private static let listeningThresholds: [Double] = [0.43, 0.50, 0.60, 0.71, 0.82, 0.90]

    /// W (ascolto chiuso) o O (ascolto aperto) -> livello.
    static func level(forListeningRatio w: Double) -> String {
        levels[index(w, thresholds: listeningThresholds)]
    }

    static func value(forListeningRatio w: Double) -> Double {
        1.0 + 0.5 * Double(index(w, thresholds: listeningThresholds))
    }

    /// Percentuale di item (0-100) -> valore (massimo 4,5).
    static func value(forItemPercent p: Double) -> Double {
        1.0 + 0.5 * Double(index(p, thresholds: [30, 42, 55, 67, 78, 87, 94]))
    }

    // MARK: Calcolo di `computed`

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
    private static func round2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    /// Indice di pronuncia della lettura: 0,5 accuratezza + 0,3 prosodia + 0,2 completezza
    /// (se la prosodia manca si ripartisce sul resto).
    private static func readingIndex(_ items: [AssessRequest.ReadingItem]) -> Double? {
        let p = items.compactMap { $0.pronunciation }
        guard !p.isEmpty else { return nil }
        let acc = mean(p.map { Double($0.accuracy) }) ?? 0
        let comp = mean(p.compactMap { $0.completeness.map(Double.init) }) ?? 100
        if let pros = mean(p.compactMap { $0.prosody.map(Double.init) }) {
            return 0.5 * acc + 0.3 * pros + 0.2 * comp
        }
        return (0.5 * acc + 0.2 * comp) / 0.7
    }

    /// Indice del parlato: 0,6 accuratezza + 0,4 prosodia.
    private static func speakingIndex(_ tasks: [AssessRequest.SpeakingTask]) -> Double? {
        let p = tasks.compactMap { $0.pronunciation }
        guard !p.isEmpty else { return nil }
        let acc = mean(p.map { Double($0.accuracy) }) ?? 0
        if let pros = mean(p.compactMap { $0.prosody.map(Double.init) }) { return 0.6 * acc + 0.4 * pros }
        return acc
    }

    static func computed(from request: AssessRequest, form: AssessmentForm) -> AssessRequest.Computed {
        var out = AssessRequest.Computed()

        let r = request.reading.flatMap { readingIndex($0.items) }
        let s = request.speaking.flatMap { speakingIndex($0.tasks) }
        let parts = [r, s].compactMap { $0 }
        if let p = mean(parts) {
            out.pronunciation = .init(index: round1(p), level: level(forPronunciationIndex: p),
                                      reading: r.map(round1), speaking: s.map(round1))
        }

        // Fluenza Azure: media delle medie di sezione 1 e 2.
        let fr = mean((request.reading?.items ?? []).compactMap { $0.pronunciation.map { Double($0.fluency) } })
        let fs = mean((request.speaking?.tasks ?? []).compactMap { $0.pronunciation.map { Double($0.fluency) } })
        if let f = mean([fr, fs].compactMap { $0 }) {
            out.azureFluency = .init(score: round1(f), level: level(forPronunciationIndex: f))
        }

        if let passages = request.listening?.passages, !passages.isEmpty {
            var num = 0.0, den = 0.0
            var perPassage: [Int] = []
            for p in passages {
                let idx = form.listening.passages.firstIndex { $0.id == p.id } ?? 0
                let w = listeningWeights[min(idx, listeningWeights.count - 1)]
                let correct = p.closed.filter { $0.correct }.count
                num += w * Double(correct) / 3.0
                den += w
                perPassage.append(correct)
            }
            if den > 0 {
                let w = num / den
                out.listening = .init(weightedClosed: round2(w), level: level(forListeningRatio: w), closedCorrect: perPassage)
            }
        }
        return out
    }

    // MARK: Grezzi

    /// Ultime due cifre dell'id dell'item: g01 -> 1. Gli item grammaticali sono 1-3, 5, 7, 9, 10, 12; i lessicali 4, 6, 8, 11.
    private static func grammarSlot(_ id: String) -> Int? {
        guard let last = id.split(separator: "-").last, last.hasPrefix("g") else { return nil }
        return Int(last.dropFirst())
    }

    static let grammarSlots: Set<Int> = [1, 2, 3, 5, 7, 9, 10, 12]
    static let lexisSlots: Set<Int> = [4, 6, 8, 11]

    static func rawMetrics(request: AssessRequest, profile: AssessmentProfile) -> RawMetrics {
        var raw = RawMetrics()
        let rp = (request.reading?.items ?? []).compactMap { $0.pronunciation }
        if !rp.isEmpty {
            raw.reading = .init(
                accuracy: mean(rp.map { Double($0.accuracy) }).map(round1),
                fluency: mean(rp.map { Double($0.fluency) }).map(round1),
                completeness: mean(rp.compactMap { $0.completeness.map(Double.init) }).map(round1),
                prosody: mean(rp.compactMap { $0.prosody.map(Double.init) }).map(round1)
            )
        }
        let sp = (request.speaking?.tasks ?? []).compactMap { $0.pronunciation }
        if !sp.isEmpty {
            raw.speaking = .init(
                accuracy: mean(sp.map { Double($0.accuracy) }).map(round1),
                fluency: mean(sp.map { Double($0.fluency) }).map(round1),
                prosody: mean(sp.compactMap { $0.prosody.map(Double.init) }).map(round1)
            )
        }
        if let passages = request.listening?.passages {
            let all = passages.flatMap { $0.closed }
            if !all.isEmpty { raw.listeningClosedPercent = round1(Double(all.filter { $0.correct }.count) / Double(all.count) * 100) }
        }
        func percent(_ slots: Set<Int>) -> Double? {
            let items = profile.itemScores.filter { item in grammarSlot(item.id).map { slots.contains($0) } ?? false }
            guard !items.isEmpty else { return nil }
            return round1(items.reduce(0) { $0 + $1.score } / Double(slots.count) * 100)
        }
        raw.gramItemsPercent = percent(grammarSlots)
        raw.lexisItemsPercent = percent(lexisSlots)
        if !profile.listeningOpenScores.isEmpty {
            raw.listeningOpenPercent = round1(profile.listeningOpenScores.reduce(0) { $0 + $1.score } / 10 * 100)
        }
        return raw
    }
}
