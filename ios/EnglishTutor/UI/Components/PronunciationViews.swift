import SwiftUI

/// Medie dei punteggi di pronuncia di una sessione o di un turno.
struct PronScores: Equatable {
    let overall: Int
    let accuracy: Int
    let fluency: Int
    let prosody: Int?

    init(overall: Int, accuracy: Int, fluency: Int, prosody: Int?) {
        self.overall = overall
        self.accuracy = accuracy
        self.fluency = fluency
        self.prosody = prosody
    }

    init(_ summary: PronunciationSummary) {
        self.init(overall: summary.overall, accuracy: summary.accuracy, fluency: summary.fluency, prosody: summary.prosody)
    }
}

enum SessionStats {
    /// Media dei punteggi dei turni dell'utente; nil se nessun turno ha la pronuncia.
    static func average(of session: TutorSession) -> PronScores? {
        let turns: [Turn] = session.orderedTurns.filter { $0.role == "user" }
        let list: [PronunciationSummary] = turns.compactMap { $0.pronunciation }
        return average(of: list)
    }

    static func average(of list: [PronunciationSummary]) -> PronScores? {
        guard !list.isEmpty else { return nil }
        let n = Double(list.count)
        let overallSum: Int = list.reduce(0) { $0 + $1.overall }
        let accuracySum: Int = list.reduce(0) { $0 + $1.accuracy }
        let fluencySum: Int = list.reduce(0) { $0 + $1.fluency }
        let pros: [Int] = list.compactMap { $0.prosody }
        var prosody: Int? = nil
        if !pros.isEmpty {
            let prosSum: Int = pros.reduce(0, +)
            prosody = Int((Double(prosSum) / Double(pros.count)).rounded())
        }
        return PronScores(
            overall: Int((Double(overallSum) / n).rounded()),
            accuracy: Int((Double(accuracySum) / n).rounded()),
            fluency: Int((Double(fluencySum) / n).rounded()),
            prosody: prosody
        )
    }
}

/// Punteggi di pronuncia e parole da curare.
struct PronunciationStrip: View {
    let scores: PronScores
    var words: [PronunciationSummary.Word] = []
    var compact: Bool = false

    init(scores: PronScores, words: [PronunciationSummary.Word] = [], compact: Bool = false) {
        self.scores = scores
        self.words = words
        self.compact = compact
    }

    init(summary: PronunciationSummary, compact: Bool = false) {
        self.init(scores: PronScores(summary), words: summary.words, compact: compact)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AdaptiveStack(spacing: 8) {
                ScoreChip(label: "Pronuncia", value: scores.overall)
                ScoreChip(label: "Accuratezza", value: scores.accuracy)
                ScoreChip(label: "Fluenza", value: scores.fluency)
                if let p = scores.prosody { ScoreChip(label: "Prosodia", value: p) }
            }
            if !words.isEmpty {
                weakWords
            }
        }
    }

    private var shownWords: [PronunciationSummary.Word] {
        Array(words.prefix(compact ? 3 : 5))
    }

    private var weakWords: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Da curare")
                .font(.caption)
                .foregroundStyle(AppColor.fgMuted)
            ForEach(shownWords, id: \.word) { (w: PronunciationSummary.Word) in
                HStack(spacing: 6) {
                    Text(w.word)
                        .font(.footnote.bold())
                        .foregroundStyle(AppColor.warn)
                        .englishText()
                    ForEach(w.phonemes, id: \.p) { (ph: PronunciationSummary.Phoneme) in
                        PhonemeChip(ipa: ph.p, score: ph.score)
                    }
                }
            }
        }
    }
}

/// Fumetto di un turno. Per l'utente le parole con accuratezza < 80 sono evidenziate.
struct TurnBubble: View {
    let turn: Turn
    var showPronunciation: Bool = false

    var body: some View {
        let isUser: Bool = turn.role == "user"
        let summary: PronunciationSummary? = isUser ? turn.pronunciation : nil
        VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            Text(attributedContent(summary))
                .font(.body)
                .foregroundStyle(AppColor.fg)
                .englishText()
                .padding(12)
                .background(isUser ? AppColor.surface : AppColor.tutorBubble, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(isUser ? 0.08 : 0), lineWidth: 1))
                .accessibilityLabel(spokenLabel(isUser: isUser, summary: summary))
            if showPronunciation, let summary {
                PronunciationStrip(summary: summary, compact: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    private func weakSet(_ summary: PronunciationSummary?) -> Set<String> {
        guard let summary else { return [] }
        var set = Set<String>()
        for w in summary.words where w.accuracy < 80 { set.insert(Self.normalize(w.word)) }
        return set
    }

    private static func normalize(_ word: String) -> String {
        word.lowercased().filter { (c: Character) -> Bool in c.isLetter || c == "'" }
    }

    private func attributedContent(_ summary: PronunciationSummary?) -> AttributedString {
        let weak: Set<String> = weakSet(summary)
        if weak.isEmpty { return AttributedString(turn.content) }
        var result = AttributedString()
        let parts: [Substring] = turn.content.split(separator: " ", omittingEmptySubsequences: false)
        for (i, part) in parts.enumerated() {
            let suffix: String = i < parts.count - 1 ? " " : ""
            var piece = AttributedString(String(part) + suffix)
            if weak.contains(Self.normalize(String(part))) {
                piece.foregroundColor = AppColor.warn
                piece.backgroundColor = AppColor.warn.opacity(0.18)
            }
            result.append(piece)
        }
        return result
    }

    private func spokenLabel(isUser: Bool, summary: PronunciationSummary?) -> String {
        var text: String = (isUser ? "Tu: " : "Tutor: ") + turn.content
        if let summary, !summary.words.isEmpty {
            text += ". Parole da curare: " + summary.words.map { $0.word }.joined(separator: ", ")
        }
        return text
    }
}
