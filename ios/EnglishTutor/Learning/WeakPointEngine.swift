import Foundation

// Logica pura del registro degli errori (docs/contratti.md §12, didattica §3-4).
// Nessuna dipendenza da SwiftData o UI: `replay` rigioca da zero le unità analizzate in ordine cronologico,
// così lo stesso codice serve dopo ogni analisi e dopo l'eliminazione di una sessione.

enum WPSeverity: Int, Comparable, Sendable {
    case low = 1, medium = 2, high = 3

    init(_ raw: String) {
        switch raw.lowercased() {
        case "high": self = .high
        case "medium": self = .medium
        default: self = .low
        }
    }

    static func < (a: WPSeverity, b: WPSeverity) -> Bool { a.rawValue < b.rawValue }

    var name: String {
        switch self {
        case .high: "high"
        case .medium: "medium"
        case .low: "low"
        }
    }
}

enum WPStatus: String, Sendable { case candidate, active, monitoring, dormant, resolved }

enum WPStage: String, Sendable {
    case controlled, guided, free

    var up: WPStage {
        switch self {
        case .controlled: .guided
        case .guided: .free
        case .free: .free
        }
    }
    var down: WPStage {
        switch self {
        case .controlled: .controlled
        case .guided: .controlled
        case .free: .guided
        }
    }
}

struct WPOccurrence: Sendable, Equatable {
    let key: String
    let count: Int
    let severity: WPSeverity
}

struct WPCheck: Sendable, Equatable {
    let key: String
    let status: String      // error_seen | used_correctly | no_opportunity
}

struct WPAttempt: Sendable, Equatable {
    let key: String
    let stage: WPStage
    let itemsAttempted: Int
    let firstAttemptCorrect: Int
}

/// Un'unità analizzata: una sessione con analisi riuscita o un test completato.
struct WPUnit: Sendable {
    enum Kind: Sendable { case session, assessment }
    let id: UUID
    let date: Date
    let kind: Kind
    var occurrences: [WPOccurrence] = []
    var checks: [WPCheck] = []
    var attempts: [WPAttempt] = []
    /// Solo per i test: chiavi dei punti deboli attivi del profilo, in ordine (avvio a freddo).
    var seedKeys: [String] = []
}

struct WPKeyInfo: Sendable {
    var mixGroup: String = "other"
    var isFalseFriend: Bool = false
    var override: String? = nil          // active | inactive
    var overrideAt: Date? = nil
}

struct WPResult: Sendable {
    struct Entry: Sendable {
        var status: WPStatus = .candidate
        var stage: WPStage = .controlled
        var activeSince: Date? = nil
        var lastSeenAt: Date? = nil
        var score: Double = 0
        var eligible: Bool = false
        var clearedOverride: Bool = false
    }
    var entries: [String: Entry] = [:]
    /// Chiavi dei punti attivi, per punteggio decrescente.
    var activeKeys: [String] = []
}

enum WeakPointEngine {
    static let scoreWindow = 8          // ultime unità per il punteggio
    static let candidateWindow = 6      // ultime unità per la candidatura
    static let maxActive = 3
    static let maxPerGroup = 2
    static let minActiveUnits = 3       // isteresi
    static let replaceMargin = 1.25
    static let coldStartSessions = 2

    private struct KeyState {
        var status: WPStatus = .candidate
        var stage: WPStage = .controlled
        var activeSinceIndex: Int? = nil
        var activeSinceDate: Date? = nil
        var lastSeenAt: Date? = nil
        var consecutiveUsed = 0
        var noOppStreak = 0
        var monitoringUnits = 0
        var freeStageReached = false
    }

    private struct Hist { var count: Int; var severity: WPSeverity }

    static func replay(units rawUnits: [WPUnit], info: [String: WPKeyInfo]) -> WPResult {
        let units = rawUnits.sorted { a, b in
            if a.date != b.date { return a.date < b.date }
            return a.id.uuidString < b.id.uuidString
        }
        var states: [String: KeyState] = [:]
        for key in info.keys { states[key] = KeyState() }
        var history: [String: [Int: Hist]] = [:]
        var cleared: Set<String> = []

        func effectiveOverride(_ key: String, at date: Date) -> String? {
            guard let ov = info[key]?.override, !cleared.contains(key) else { return nil }
            if let at = info[key]?.overrideAt, date < at { return nil }
            return ov
        }

        func score(_ key: String, at i: Int) -> Double {
            guard let h = history[key] else { return 0 }
            var total = 0.0
            for j in max(0, i - (scoreWindow - 1))...max(0, i) {
                guard let e = h[j] else { continue }
                total += Double(e.severity.rawValue) * Double(min(e.count, 3)) * pow(0.7, Double(i - j))
            }
            return total
        }

        func eligible(_ key: String, at i: Int) -> Bool {
            guard let h = history[key] else { return false }
            var distinct = 0
            var strong = false
            for j in max(0, i - (candidateWindow - 1))...max(0, i) {
                guard let e = h[j] else { continue }
                distinct += 1
                if e.severity == .high && e.count >= 2 { strong = true }
                if e.severity == .high && (info[key]?.isFalseFriend ?? false) { strong = true }
            }
            return distinct >= 2 || strong
        }

        func maxSeverity(_ key: String) -> WPSeverity {
            (history[key]?.values.map(\.severity).max()) ?? .low
        }

        func ranks(_ a: String, before b: String, at i: Int) -> Bool {
            let sa = score(a, at: i), sb = score(b, at: i)
            if sa != sb { return sa > sb }
            let va = maxSeverity(a), vb = maxSeverity(b)
            if va != vb { return va > vb }
            let la = states[a]?.lastSeenAt ?? Date.distantPast, lb = states[b]?.lastSeenAt ?? Date.distantPast
            if la != lb { return la > lb }
            return a < b
        }

        for (i, unit) in units.enumerated() {
            // 1. Occorrenze (con recidiva)
            for occ in unit.occurrences {
                var st = states[occ.key] ?? KeyState()
                var h = history[occ.key] ?? [:]
                if let e = h[i] { h[i] = Hist(count: e.count + occ.count, severity: max(e.severity, occ.severity)) }
                else { h[i] = Hist(count: occ.count, severity: occ.severity) }
                history[occ.key] = h
                st.lastSeenAt = unit.date
                st.consecutiveUsed = 0
                st.noOppStreak = 0
                if st.status == .monitoring || st.status == .resolved || st.status == .dormant {
                    st.status = .candidate
                    st.monitoringUnits = 0
                    st.activeSinceIndex = nil
                    st.activeSinceDate = nil
                }
                states[occ.key] = st
                if occ.severity == .high, info[occ.key]?.override == "inactive",
                   unit.date > (info[occ.key]?.overrideAt ?? Date.distantPast) {
                    cleared.insert(occ.key)
                }
            }

            // 2. Controlli sui punti attivi
            for chk in unit.checks {
                var st = states[chk.key] ?? KeyState()
                switch chk.status {
                case "used_correctly":
                    st.consecutiveUsed += 1
                    st.noOppStreak = 0
                case "error_seen":
                    st.consecutiveUsed = 0
                    st.noOppStreak = 0
                    if st.status == .monitoring || st.status == .resolved || st.status == .dormant {
                        st.status = .candidate
                        st.monitoringUnits = 0
                    }
                    if info[chk.key]?.override == "inactive",
                       unit.date > (info[chk.key]?.overrideAt ?? Date.distantPast) {
                        cleared.insert(chk.key)
                    }
                default:
                    st.noOppStreak += 1
                }
                states[chk.key] = st
            }

            // 3. Esercizi: stage
            for att in unit.attempts where att.itemsAttempted > 0 {
                var st = states[att.key] ?? KeyState()
                let ratio = Double(att.firstAttemptCorrect) / Double(att.itemsAttempted)
                if ratio >= 0.8 {
                    st.stage = st.stage.up
                    if att.stage == .free { st.freeStageReached = true }
                } else if ratio < 0.4 {
                    st.stage = st.stage.down
                }
                states[att.key] = st
            }

            // 4. Monitoraggio e uscite
            for key in states.keys.sorted() {
                var st = states[key]!
                if st.status == .monitoring {
                    if history[key]?[i] == nil { st.monitoringUnits += 1 }
                    if st.monitoringUnits >= 6 { st.status = .resolved }
                } else if st.status == .active, effectiveOverride(key, at: unit.date) != "active" {
                    if (st.consecutiveUsed >= 3 && st.freeStageReached) || st.consecutiveUsed >= 6 {
                        st.status = .monitoring
                        st.monitoringUnits = 0
                        st.activeSinceIndex = nil
                        st.activeSinceDate = nil
                    } else if st.noOppStreak >= 8 {
                        st.status = .dormant
                        st.activeSinceIndex = nil
                        st.activeSinceDate = nil
                    }
                }
                states[key] = st
            }

            // 5. Selezione
            func activate(_ key: String) {
                var st = states[key] ?? KeyState()
                if st.status != .active {
                    st.status = .active
                    st.activeSinceIndex = i
                    st.activeSinceDate = unit.date
                    st.noOppStreak = 0
                }
                states[key] = st
            }
            func deactivate(_ key: String) {
                var st = states[key] ?? KeyState()
                st.status = .candidate
                st.activeSinceIndex = nil
                st.activeSinceDate = nil
                states[key] = st
            }

            // Override "active": i 3 più recenti occupano i posti.
            let forced: [String] = states.keys
                .filter { effectiveOverride($0, at: unit.date) == "active" }
                .sorted { (info[$0]?.overrideAt ?? Date.distantPast) > (info[$1]?.overrideAt ?? Date.distantPast) }
                .prefix(maxActive).map { $0 }

            // Avvio a freddo: dopo un test, finché non ci sono 2 sessioni analizzate, valgono i punti del test.
            var lastAssessment: Int? = nil
            for j in 0...i where units[j].kind == .assessment { lastAssessment = j }
            var coldSeeds: [String]? = nil
            if let a = lastAssessment, !units[a].seedKeys.isEmpty {
                var sessionsAfter = 0
                if a + 1 <= i { for j in (a + 1)...i where units[j].kind == .session { sessionsAfter += 1 } }
                if sessionsAfter < coldStartSessions { coldSeeds = units[a].seedKeys }
            }

            if let seeds = coldSeeds {
                var chosen: [String] = forced
                for key in seeds where chosen.count < maxActive && !chosen.contains(key) {
                    if effectiveOverride(key, at: unit.date) == "inactive" { continue }
                    chosen.append(key)
                }
                for key in states.keys.sorted() where states[key]?.status == .active && !chosen.contains(key) { deactivate(key) }
                for key in chosen { activate(key) }
                continue
            }

            // Normale
            for key in states.keys.sorted() where states[key]?.status == .active && effectiveOverride(key, at: unit.date) == "inactive" {
                deactivate(key)
            }
            for key in forced { activate(key) }
            var active: [String] = states.keys.sorted().filter { states[$0]?.status == .active }
            if active.count > maxActive {
                // Caso limite: più attivi del consentito. Si tolgono i non forzati con punteggio più basso.
                let removable = active.filter { !forced.contains($0) }.sorted { ranks($1, before: $0, at: i) }
                for key in removable where active.count > maxActive {
                    deactivate(key)
                    active.removeAll { $0 == key }
                }
            }

            var groupCount: [String: Int] = [:]
            for key in active { groupCount[info[key]?.mixGroup ?? "other", default: 0] += 1 }

            let candidates: [String] = states.keys
                .filter { states[$0]?.status == .candidate && eligible($0, at: i) && effectiveOverride($0, at: unit.date) != "inactive" }
                .sorted { ranks($0, before: $1, at: i) }

            var filled = false
            var remaining: [String] = []
            for key in candidates {
                let group = info[key]?.mixGroup ?? "other"
                if active.count < maxActive, groupCount[group, default: 0] < maxPerGroup {
                    activate(key)
                    active.append(key)
                    groupCount[group, default: 0] += 1
                    filled = true
                } else {
                    remaining.append(key)
                }
            }

            // Sostituzione: al massimo una per analisi, e solo se non si è già riempito un posto.
            if !filled, active.count >= maxActive, !remaining.isEmpty {
                let replaceable = active
                    .filter { key in
                        guard !forced.contains(key), let since = states[key]?.activeSinceIndex else { return false }
                        return i - since >= minActiveUnits
                    }
                    .sorted { ranks($1, before: $0, at: i) }   // dal peggiore
                if let worst = replaceable.first {
                    let worstGroup = info[worst]?.mixGroup ?? "other"
                    for cand in remaining {
                        let group = info[cand]?.mixGroup ?? "other"
                        let after = groupCount[group, default: 0] - (group == worstGroup ? 1 : 0) + 1
                        if after <= maxPerGroup, score(cand, at: i) >= score(worst, at: i) * replaceMargin {
                            deactivate(worst)
                            activate(cand)
                            break
                        }
                    }
                }
            }
        }

        // Risultato
        var result = WPResult()
        let last = max(0, units.count - 1)
        for (key, st) in states {
            var e = WPResult.Entry()
            e.status = st.status
            e.stage = st.stage
            e.activeSince = st.activeSinceDate
            e.lastSeenAt = st.lastSeenAt
            e.score = units.isEmpty ? 0 : score(key, at: last)
            e.eligible = units.isEmpty ? false : eligible(key, at: last)
            e.clearedOverride = cleared.contains(key)
            result.entries[key] = e
        }
        let entries = result.entries
        let activeKeys: [String] = entries.filter { $0.value.status == .active }.map { $0.key }
        result.activeKeys = activeKeys.sorted { a, b in
            let sa = entries[a]?.score ?? 0, sb = entries[b]?.score ?? 0
            return sa != sb ? sa > sb : a < b
        }
        return result
    }
}
