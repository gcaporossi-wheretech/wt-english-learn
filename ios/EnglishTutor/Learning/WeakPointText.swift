import Foundation

// Stringhe `weakPoints` (contratti §12.4) e scelta dell'esercizio (§12.5): logica pura.

struct WPDetailOccurrence: Sendable {
    let date: Date
    let severity: WPSeverity
    let original: String
    let corrected: String
    let practiceSentence: String
    let ipa: String?
}

/// Un punto del registro con i dati che servono a costruire stringa ed esercizio.
struct WPDetail: Sendable {
    let key: String
    let category: String
    let label: String
    let score: Double
    let stage: WPStage
    let lastExerciseAt: Date?
    let occurrences: [WPDetailOccurrence]
}

/// Esercizio proposto per un punto debole: tutto ciò che serve a mostrarlo e a lanciarlo.
struct ExerciseProposal: Sendable, Equatable {
    let weakPointKey: String
    let label: String
    let category: String
    let categoryTitleIt: String
    let exerciseType: String
    let exerciseTitleIt: String
    let stage: String
    let items: Int
    let minutes: Int
    let spec: ExerciseSpec

    /// Titolo breve (3-4 parole) per CarPlay.
    var shortTitle: String { WeakPointText.truncateWords(categoryTitleIt, 4) }
}

enum WeakPointText {
    static let maxLength = 200

    static func isPronunciation(_ category: String) -> Bool {
        category.hasPrefix("pronunciation_") || category.hasPrefix("prosody_")
    }

    /// `"` -> `'`, `;` -> `,`, spazi compressi.
    static func clean(_ text: String) -> String {
        let replaced = text.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: ";", with: ",")
        return replaced.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func truncateWords(_ text: String, _ n: Int) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        return words.count <= n ? words.joined(separator: " ") : words.prefix(n).joined(separator: " ")
    }

    /// Occorrenze ordinate: gravità decrescente, poi la più recente.
    private static func bySeverity(_ occ: [WPDetailOccurrence]) -> [WPDetailOccurrence] {
        occ.sorted { a, b in a.severity != b.severity ? a.severity > b.severity : a.date > b.date }
    }

    /// Stringa per il tutor: in inglese, senza `;`, al massimo 200 caratteri.
    static func string(for d: WPDetail) -> String {
        let label = d.label.replacingOccurrences(of: ";", with: ",").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")

        if isPronunciation(d.category) {
            var words: [String] = []
            for occ in d.occurrences.sorted(by: { $0.date > $1.date }) {
                let w = truncateWords(clean(occ.original), 3)
                if !w.isEmpty, !words.contains(where: { $0.lowercased() == w.lowercased() }) { words.append(w) }
                if words.count == 3 { break }
            }
            guard !words.isEmpty else { return finish(label) }
            var s = "\(label): words " + words.map { "\"\($0)\"" }.joined(separator: ", ")
            let ipa = d.occurrences.sorted(by: { $0.date > $1.date }).compactMap { $0.ipa }.first { !$0.isEmpty }
            if let ipa { s += ", target \(clean(ipa))" }
            return finish(s)
        }

        guard let best = bySeverity(d.occurrences).first(where: { !$0.original.isEmpty && !$0.corrected.isEmpty }) else {
            return finish(label)
        }
        for n in [12, 8, 5] {
            let s = "\(label): he says \"\(truncateWords(clean(best.original), n))\", target \"\(truncateWords(clean(best.corrected), n))\""
            if s.count <= maxLength { return s }
        }
        return finish("\(label): he says \"\(truncateWords(clean(best.original), 5))\", target \"\(truncateWords(clean(best.corrected), 5))\"")
    }

    /// Tronca a 200 caratteri senza lasciare un `"` aperto.
    private static func finish(_ text: String) -> String {
        guard text.count > maxLength else { return text }
        var cut = String(text.prefix(maxLength - 1))
        if cut.filter({ $0 == "\"" }).count % 2 == 1 { cut += "\"" } else { cut = String(text.prefix(maxLength)) }
        return cut
    }

    // MARK: - Esercizio

    /// Esercizio per un punto: tipo da `drillTable`, 3-10 giri. In CarPlay stage `controlled` e 5 giri.
    static func proposal(for d: WPDetail, taxonomy: Taxonomy, carPlay: Bool) -> ExerciseProposal {
        let stage: WPStage = carPlay ? .controlled : d.stage
        let type = taxonomy.exerciseType(category: d.category, stage: stage.rawValue)
        let items = carPlay ? 5 : min(max(taxonomy.defaultItems(exerciseType: type), 3), 10)
        let ordered = bySeverity(d.occurrences)

        var examples: [ExerciseSpec.Example] = []
        for occ in ordered where !occ.original.isEmpty && !occ.corrected.isEmpty && examples.count < 4 {
            let said = String(clean(occ.original).prefix(120))
            if examples.contains(where: { $0.said == said }) { continue }
            examples.append(.init(said: said, target: String(clean(occ.corrected).prefix(120))))
        }
        var models: [String] = []
        for occ in ordered where !occ.practiceSentence.isEmpty && models.count < 4 {
            let m = String(clean(occ.practiceSentence).prefix(160))
            if !models.contains(m) { models.append(m) }
        }

        let spec = ExerciseSpec(
            weakPoint: string(for: d),
            category: d.category,
            exerciseType: type,
            stage: stage.rawValue,
            items: items,
            examples: examples,
            modelSentences: models
        )
        return ExerciseProposal(
            weakPointKey: d.key,
            label: d.label,
            category: d.category,
            categoryTitleIt: taxonomy.titleIt(d.category),
            exerciseType: type,
            exerciseTitleIt: taxonomy.exerciseTypes[type]?.titleIt ?? type,
            stage: stage.rawValue,
            items: items,
            minutes: taxonomy.exerciseTypes[type]?.minutes ?? 5,
            spec: spec
        )
    }

    /// Il punto attivo con punteggio più alto non esercitato nelle ultime 24 ore (se tutti lo sono: il più alto).
    /// `actives` è già ordinato per punteggio decrescente.
    static func pickForExercise(_ actives: [WPDetail], now: Date = Date()) -> WPDetail? {
        actives.first { $0.lastExerciseAt == nil || now.timeIntervalSince($0.lastExerciseAt!) > 24 * 3600 } ?? actives.first
    }
}
