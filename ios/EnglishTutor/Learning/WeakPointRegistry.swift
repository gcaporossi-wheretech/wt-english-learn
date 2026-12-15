import Foundation
import Observation
import SwiftData

/// Collega `WeakPointEngine` (logica pura) a SwiftData: aggiorna il registro dopo ogni analisi,
/// mantiene gli stati e fornisce stringhe `weakPoints`, punti per l'analisi ed esercizio consigliato.
@MainActor
final class WeakPointRegistry {
    static let shared = WeakPointRegistry()

    private var context: ModelContext { DataStore.shared.container.mainContext }
    private let taxonomy = Taxonomy.shared
    private var didCompute = false

    private init() {}

    // MARK: - Ingresso dei dati

    /// Dopo un'analisi di sessione riuscita: occorrenze, controlli dei punti attivi, esito dell'esercizio.
    func record(review: SessionReview, session: TutorSession) {
        removeRecords(sessionId: session.id)
        let date = session.endedAt ?? Date()
        let source = session.mode == "exercise" ? "exercise" : "session"
        var points = allPoints()

        for c in review.corrections {
            let point = findOrCreate(category: c.category, pattern: c.pattern, label: c.patternLabel, points: &points)
            point.label = c.patternLabel
            point.lastSeenAt = date
            let occ = ErrorOccurrence(
                sessionId: session.id, date: date, source: source, count: max(c.occurrencesInSession, 1),
                maxSeverity: c.severity, original: c.original, corrected: c.corrected,
                practiceSentence: c.practiceSentence, explanation: c.explanation, ipa: c.ipa, turnIndex: c.turnIndex
            )
            context.insert(occ)
            occ.weakPoint = point
        }
        for chk in review.summary.activePointsCheck {
            guard let point = points.first(where: { $0.key == chk.key }) else { continue }
            let check = PointCheck(sessionId: session.id, date: date, status: chk.status, evidence: chk.evidence)
            context.insert(check)
            check.weakPoint = point
        }
        if session.mode == "exercise", let rec = session.exerciseRecord {
            let r = review.exerciseResult
            context.insert(ExerciseAttempt(
                date: date, sessionId: session.id, weakPointKey: rec.weakPointKey, exerciseType: rec.exerciseType,
                stage: rec.stage, itemsAttempted: r.itemsAttempted, firstAttemptCorrect: r.firstAttemptCorrect,
                correctAfterHelp: r.correctAfterHelp, notCorrected: r.notCorrected
            ))
        }
        recompute()
    }

    /// Esercizio chiuso senza analisi utile (troppo breve o fallita): non conta per stage, ma evita di riproporlo subito.
    func recordAbandonedExercise(session: TutorSession) {
        guard session.mode == "exercise", let rec = session.exerciseRecord else { return }
        removeRecords(sessionId: session.id)
        context.insert(ExerciseAttempt(
            date: session.endedAt ?? Date(), sessionId: session.id, weakPointKey: rec.weakPointKey,
            exerciseType: rec.exerciseType, stage: rec.stage, itemsAttempted: 0,
            firstAttemptCorrect: 0, correctAfterHelp: 0, notCorrected: 0
        ))
        recompute()
    }

    /// Dopo un test completato: i punti deboli del profilo (avvio a freddo) e i pattern sbagliati negli item.
    func record(profile: AssessmentProfile, result: AssessmentResult) {
        removeRecords(sessionId: result.id)
        var points = allPoints()
        for w in profile.activeWeakPoints {
            let point = findOrCreate(category: w.category, pattern: w.pattern, label: w.patternLabel, points: &points)
            point.label = w.patternLabel
            point.lastSeenAt = result.takenAt
            let occ = ErrorOccurrence(
                sessionId: result.id, date: result.takenAt, source: "assessment", count: 1, maxSeverity: w.severity,
                original: w.exampleOriginal, corrected: w.exampleCorrected, practiceSentence: w.practiceSentence,
                explanation: "", ipa: nil, turnIndex: nil
            )
            context.insert(occ)
            occ.weakPoint = point
        }
        for item in profile.itemScores where item.score == 0 {
            guard let pattern = item.pattern, !pattern.isEmpty else { continue }
            // Il profilo non porta la categoria dell'item: se il pattern è già nel registro lo si usa, altrimenti `other_error`.
            let point: WeakPoint
            if let existing = points.first(where: { $0.pattern == pattern }) {
                point = existing
            } else {
                point = findOrCreate(category: "other_error", pattern: pattern, label: pattern.replacingOccurrences(of: "_", with: " "), points: &points)
            }
            point.lastSeenAt = result.takenAt
            let occ = ErrorOccurrence(
                sessionId: result.id, date: result.takenAt, source: "assessment", count: 1, maxSeverity: "medium",
                original: "", corrected: "", practiceSentence: "", explanation: item.note ?? "", ipa: nil, turnIndex: nil
            )
            context.insert(occ)
            occ.weakPoint = point
        }
        recompute()
    }

    /// Elimina una sessione e tutto ciò che ne deriva, poi ricalcola il registro.
    func deleteSession(_ session: TutorSession) {
        let id = session.id
        context.delete(session)
        removeRecords(sessionId: id)
        recompute()
    }

    /// Elimina un test (es. "Annulla il test") e le occorrenze che ha generato.
    func deleteAssessment(_ result: AssessmentResult) {
        let id = result.id
        context.delete(result)
        removeRecords(sessionId: id)
        recompute()
    }

    /// Menu "Segna come attivo / non più attivo": `nil` toglie l'override.
    func setOverride(key: String, to value: String?) {
        guard let point = allPoints().first(where: { $0.key == key }) else { return }
        point.userOverride = value
        point.userOverrideAt = value == nil ? nil : Date()
        recompute()
    }

    /// Il vecchio campo libero in Impostazioni diventa voci del registro con override "attivo" (una sola volta).
    func migrateLegacyWeakPoints() {
        let legacy = AppSettings.legacyWeakPoints
        guard !legacy.isEmpty else { return }
        for (i, line) in legacy.prefix(3).enumerated() {
            let label = String(WeakPointText.clean(line).prefix(WeakPointText.maxLength))
            guard !label.isEmpty else { continue }
            let key = "other_error/legacy_\(i + 1)"
            guard !allPoints().contains(where: { $0.key == key }) else { continue }
            let point = WeakPoint(key: key, category: "other_error", pattern: "legacy_\(i + 1)", label: label)
            point.userOverride = "active"
            point.userOverrideAt = Date()
            context.insert(point)
        }
        AppSettings.removeLegacyWeakPoints()
        recompute()
    }

    // MARK: - Letture per le schermate e per il motore

    /// Punti attivi (max 3), per punteggio decrescente.
    func activePoints() -> [WeakPoint] {
        if !didCompute { recompute() }
        return allPoints().filter { $0.status == "active" }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }
    }

    /// Stringhe `weakPoints` per `/api/chat`: da fissare a inizio sessione e mandare identiche a ogni turno.
    func weakPointStrings() -> [String] {
        activePoints().prefix(5).map { WeakPointText.string(for: detail(of: $0)) }
    }

    func activePointsForAnalysis() -> [AnalyzeRequest.ActivePoint] {
        activePoints().map { AnalyzeRequest.ActivePoint(key: $0.key, label: String($0.label.prefix(80))) }
    }

    /// Tutte le voci non risolte, per punteggio decrescente (max 80, ciascuna ≤ 90 caratteri).
    func knownPatterns() -> [String] {
        allPoints()
            .filter { $0.status != "resolved" && $0.key.count <= 90 }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }
            .prefix(80).map { $0.key }
    }

    /// Esercizio consigliato (punto attivo più alto non esercitato nelle ultime 24 ore).
    func recommendedExercise(carPlay: Bool = false) -> ExerciseProposal? {
        let actives = activePoints().map { detail(of: $0) }
        guard let d = WeakPointText.pickForExercise(actives) else { return nil }
        return WeakPointText.proposal(for: d, taxonomy: taxonomy, carPlay: carPlay)
    }

    /// Esercizio su un punto qualsiasi del registro ("Esercitati").
    func exercise(forKey key: String, carPlay: Bool = false) -> ExerciseProposal? {
        guard let point = allPoints().first(where: { $0.key == key }) else { return nil }
        return WeakPointText.proposal(for: detail(of: point), taxonomy: taxonomy, carPlay: carPlay)
    }

    /// Stringa `weakPoints` di un punto (anche non attivo).
    func weakPointString(for point: WeakPoint) -> String { WeakPointText.string(for: detail(of: point)) }

    // MARK: - Interni

    private func allPoints() -> [WeakPoint] { (try? context.fetch(FetchDescriptor<WeakPoint>())) ?? [] }

    private func detail(of p: WeakPoint) -> WPDetail {
        WPDetail(
            key: p.key, category: p.category, label: p.label, score: p.score,
            stage: WPStage(rawValue: p.stage) ?? .controlled, lastExerciseAt: p.lastExerciseAt,
            occurrences: p.occurrences.map {
                WPDetailOccurrence(date: $0.date, severity: WPSeverity($0.maxSeverity), original: $0.original,
                                   corrected: $0.corrected, practiceSentence: $0.practiceSentence, ipa: $0.ipa)
            }
        )
    }

    /// Cerca per `categoria/pattern`; se non c'è ma esiste lo stesso `pattern` con altra categoria, usa quella.
    private func findOrCreate(category: String, pattern: String, label: String, points: inout [WeakPoint]) -> WeakPoint {
        let key = "\(category)/\(pattern)"
        if let p = points.first(where: { $0.key == key }) { return p }
        if let p = points.first(where: { $0.pattern == pattern }) { return p }
        let p = WeakPoint(key: key, category: category, pattern: pattern, label: label)
        context.insert(p)
        points.append(p)
        return p
    }

    private func removeRecords(sessionId: UUID) {
        for o in (try? context.fetch(FetchDescriptor<ErrorOccurrence>())) ?? [] where o.sessionId == sessionId { context.delete(o) }
        for c in (try? context.fetch(FetchDescriptor<PointCheck>())) ?? [] where c.sessionId == sessionId { context.delete(c) }
        for a in (try? context.fetch(FetchDescriptor<ExerciseAttempt>())) ?? [] where a.sessionId == sessionId { context.delete(a) }
    }

    /// Rigioca tutte le unità analizzate e riscrive stati, stage e punteggi nelle voci.
    func recompute() {
        didCompute = true
        let points = allPoints()
        let sessions = (try? context.fetch(FetchDescriptor<TutorSession>())) ?? []
        let tests = (try? context.fetch(FetchDescriptor<AssessmentResult>())) ?? []
        let attempts = (try? context.fetch(FetchDescriptor<ExerciseAttempt>())) ?? []

        var bySession: [UUID: WPUnit] = [:]
        for s in sessions where s.analysisStatus == "done" {
            bySession[s.id] = WPUnit(id: s.id, date: s.endedAt ?? s.startedAt, kind: .session)
        }
        for t in tests where t.status == "completed" {
            var unit = WPUnit(id: t.id, date: t.takenAt, kind: .assessment)
            if let profile = t.profile {
                for w in profile.activeWeakPoints {
                    let key = "\(w.category)/\(w.pattern)"
                    let resolved = points.first(where: { $0.key == key }) ?? points.first(where: { $0.pattern == w.pattern })
                    unit.seedKeys.append(resolved?.key ?? key)
                }
            }
            bySession[t.id] = unit
        }
        for p in points {
            for o in p.occurrences where bySession[o.sessionId] != nil {
                bySession[o.sessionId]?.occurrences.append(WPOccurrence(key: p.key, count: o.count, severity: WPSeverity(o.maxSeverity)))
            }
            for c in p.checks where bySession[c.sessionId] != nil {
                bySession[c.sessionId]?.checks.append(WPCheck(key: p.key, status: c.status))
            }
        }
        for a in attempts where bySession[a.sessionId] != nil {
            bySession[a.sessionId]?.attempts.append(WPAttempt(
                key: a.weakPointKey, stage: WPStage(rawValue: a.stage) ?? .controlled,
                itemsAttempted: a.itemsAttempted, firstAttemptCorrect: a.firstAttemptCorrect
            ))
        }

        var info: [String: WPKeyInfo] = [:]
        for p in points {
            info[p.key] = WPKeyInfo(
                mixGroup: taxonomy.mixGroup(p.category),
                isFalseFriend: p.category == "false_friend_word",
                override: p.userOverride,
                overrideAt: p.userOverrideAt
            )
        }

        let result = WeakPointEngine.replay(units: Array(bySession.values), info: info)
        for p in points {
            guard let e = result.entries[p.key] else { continue }
            p.status = e.status.rawValue
            p.stage = e.stage.rawValue
            p.activeSince = e.activeSince
            p.score = e.score
            if let seen = e.lastSeenAt { p.lastSeenAt = seen }
            if e.clearedOverride { p.userOverride = nil; p.userOverrideAt = nil }
            p.lastExerciseAt = attempts.filter { $0.weakPointKey == p.key }.map(\.date).max()
        }
        try? context.save()
    }
}

/// Contesto per il tutor ricavato dall'ultimo test completato.
@MainActor
enum TutorContext {
    /// `levelProfile` da mandare a `/api/chat` e `/api/exercise`; nil se non c'è ancora un test.
    static func levelProfile() -> LevelProfile? {
        let tests = (try? DataStore.shared.context.fetch(FetchDescriptor<AssessmentResult>())) ?? []
        let latest = tests.filter { $0.status == "completed" }.sorted { $0.takenAt > $1.takenAt }.first { $0.profile != nil }
        guard let profile = latest?.profile, let level = profile.overall.level,
              AssessmentScoring.levels.contains(level) else { return nil }
        let advice = profile.tutorAdvice
        return LevelProfile(
            overall: level,
            startSpeed: advice.startSpeed,
            vocabularyComplexity: advice.vocabularyComplexity,
            pronunciationEmphasis: advice.pronunciationEmphasis
        )
    }
}
