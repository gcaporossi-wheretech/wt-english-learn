import Foundation
import SwiftData

/// Metriche dei grafici, soglie di rumore (didattica §5.5) e scelta della forma successiva (§5.7).
enum AssessmentAnalytics {
    /// Chiavi delle metriche: aree, complessivo e due grezzi.
    static let metricKeys = ["overall", "pronunciation", "fluency", "grammar", "lexis", "listening", "prosody", "accuracy"]
    private static let areaKeys: Set<String> = ["overall", "pronunciation", "fluency", "grammar", "lexis", "listening"]

    /// Valori di un test per metrica: livelli numerici di Opus (1,0-5,0) e grezzi 0-100.
    static func metrics(of result: AssessmentResult) -> [String: Double] {
        var m: [String: Double] = [:]
        if let p = result.profile {
            if let v = p.overall.value { m["overall"] = v }
            if let v = p.areas.pronunciation.value { m["pronunciation"] = v }
            if let v = p.areas.fluency.value { m["fluency"] = v }
            if let v = p.areas.grammar.value { m["grammar"] = v }
            if let v = p.areas.lexis.value { m["lexis"] = v }
            if let v = p.areas.listening.value { m["listening"] = v }
        }
        if let raw = result.rawMetrics {
            let pros = [raw.reading?.prosody, raw.speaking?.prosody].compactMap { $0 }
            if !pros.isEmpty { m["prosody"] = pros.reduce(0, +) / Double(pros.count) }
            let acc = [raw.reading?.accuracy, raw.speaking?.accuracy].compactMap { $0 }
            if !acc.isEmpty { m["accuracy"] = acc.reduce(0, +) / Double(acc.count) }
        }
        return m
    }

    /// Rumore provvisorio (prima della taratura): 0,5 per area, 0,25 per il complessivo, 3 punti per i grezzi.
    static func provisionalNoise(_ metric: String) -> Double {
        if metric == "overall" { return 0.25 }
        return areaKeys.contains(metric) ? 0.5 : 3
    }

    static func noiseThreshold(_ metric: String, calibration: NoiseCalibration?) -> Double {
        calibration?.metrics[metric] ?? provisionalNoise(metric)
    }

    enum Change: Equatable {
        case up(Double)
        case down(Double)
        case stable
    }

    /// Variazione tra due test: "stabile" se non supera il rumore.
    static func change(metric: String, from old: Double, to new: Double, calibration: NoiseCalibration?) -> Change {
        let delta = new - old
        if abs(delta) <= noiseThreshold(metric, calibration: calibration) { return .stable }
        return delta > 0 ? .up(delta) : .down(delta)
    }

    /// Test completati, dal più vecchio.
    @MainActor
    static func completedResults(in context: ModelContext) -> [AssessmentResult] {
        ((try? context.fetch(FetchDescriptor<AssessmentResult>())) ?? [])
            .filter { $0.status == "completed" }
            .sorted { $0.takenAt < $1.takenAt }
    }

    /// Baseline: media dei due test iniziali (o il solo primo, finché manca il secondo).
    @MainActor
    static func baselineMetrics(in context: ModelContext) -> [String: Double] {
        let baselines = completedResults(in: context).filter { $0.kind == "baseline" }.prefix(2).map { metrics(of: $0) }
        var out: [String: Double] = [:]
        for key in metricKeys {
            let values = baselines.compactMap { $0[key] }
            if !values.isEmpty { out[key] = values.reduce(0, +) / Double(values.count) }
        }
        return out
    }

    @MainActor
    static func currentCalibration(in context: ModelContext) -> NoiseCalibration? {
        ((try? context.fetch(FetchDescriptor<NoiseCalibration>())) ?? []).max { $0.computedAt < $1.computedAt }
    }

    /// Ricalcola il rumore dalla coppia di test iniziali: `max(0,25; |A-B|)` per aree e complessivo,
    /// `max(2; |A-B|)` per i grezzi. Una sola riga attiva.
    @MainActor
    static func recalibrate(in context: ModelContext) {
        let baselines = completedResults(in: context).filter { $0.kind == "baseline" }
        guard baselines.count >= 2 else { return }
        let a = metrics(of: baselines[0]), b = metrics(of: baselines[1])
        var noise: [String: Double] = [:]
        for key in metricKeys {
            guard let x = a[key], let y = b[key] else { continue }
            noise[key] = max(areaKeys.contains(key) ? 0.25 : 2, abs(x - y))
        }
        guard let data = try? JSONEncoder().encode(noise) else { return }
        for old in (try? context.fetch(FetchDescriptor<NoiseCalibration>())) ?? [] { context.delete(old) }
        let second = baselines[1]
        context.insert(NoiseCalibration(
            computedAt: Date(), metricsJSON: data, rubricVersion: second.rubricVersion,
            scoringVersion: second.scoringVersion, model: second.model
        ))
        try? context.save()
    }

    // MARK: - Forma successiva

    struct HistoryEntry: Sendable {
        let formId: String
        let takenAt: Date
        let isCompleted: Bool
    }

    struct Plan: Sendable, Equatable {
        let formId: String
        let kind: String        // baseline | periodic
    }

    /// Prima form-00, poi form-01 per la taratura (entrambi baseline), poi le periodiche senza ripetizioni:
    /// mai la stessa due volte di seguito, prima quelle mai usate, poi la meno recente; form-00 rientra dopo 12 mesi.
    static func nextPlan(history: [HistoryEntry], forms: [FormsListResponse.Info], now: Date = Date()) -> Plan? {
        let done = history.filter { $0.isCompleted }.sorted { $0.takenAt < $1.takenAt }
        let ids = forms.map(\.formId).sorted()
        guard !ids.isEmpty else { return nil }

        if done.isEmpty { return Plan(formId: ids.contains("form-00") ? "form-00" : ids[0], kind: "baseline") }
        if done.count == 1, ids.contains("form-01"), done[0].formId != "form-01" {
            return Plan(formId: "form-01", kind: "baseline")
        }

        var lastUse: [String: Date] = [:]
        for h in done { lastUse[h.formId] = h.takenAt }
        let lastFormId = done.last?.formId
        let yearAgo = now.addingTimeInterval(-365 * 86400)
        let pool = forms.filter { info in
            if info.formId == lastFormId { return false }
            if info.formId == "form-00" { return (lastUse["form-00"] ?? Date.distantPast) < yearAgo }
            return true
        }.map(\.formId).sorted()
        let candidates = pool.isEmpty ? ids.filter { $0 != lastFormId } : pool
        guard !candidates.isEmpty else { return Plan(formId: ids[0], kind: "periodic") }
        if let fresh = candidates.first(where: { lastUse[$0] == nil }) { return Plan(formId: fresh, kind: "periodic") }
        let oldest = candidates.min { (lastUse[$0] ?? Date.distantPast) < (lastUse[$1] ?? Date.distantPast) }
        return Plan(formId: oldest ?? candidates[0], kind: "periodic")
    }
}
