import Foundation

/// Riassunto di Azure Pronunciation Assessment per un turno: stesso formato che il proxy si aspetta.
struct PronunciationSummary: Codable, Sendable, Equatable {
    struct Phoneme: Codable, Sendable, Equatable { let p: String; let score: Int }
    struct Word: Codable, Sendable, Equatable {
        let word: String
        let accuracy: Int
        let error: String
        let phonemes: [Phoneme]
    }

    let overall: Int
    let accuracy: Int
    let fluency: Int
    let prosody: Int?
    let words: [Word]
    let prosodyIssues: [String]

    /// Combina i risultati JSON di Azure (uno per frase riconosciuta). Stessa logica di web/speech.js.
    static func from(segments: [[String: Any]]) -> PronunciationSummary? {
        var totals = (overall: 0.0, accuracy: 0.0, fluency: 0.0, prosody: 0.0, prosodyN: 0.0, n: 0.0)
        var allWords: [[String: Any]] = []
        for seg in segments {
            guard let best = (seg["NBest"] as? [[String: Any]])?.first,
                  let pa = best["PronunciationAssessment"] as? [String: Any] else { continue }
            let words = (best["Words"] as? [[String: Any]] ?? []).filter { $0["PronunciationAssessment"] != nil }
            guard !words.isEmpty else { continue }
            let k = Double(words.count)
            totals.overall += (pa["PronScore"] as? Double ?? 0) * k
            totals.accuracy += (pa["AccuracyScore"] as? Double ?? 0) * k
            totals.fluency += (pa["FluencyScore"] as? Double ?? 0) * k
            if let pros = pa["ProsodyScore"] as? Double { totals.prosody += pros * k; totals.prosodyN += k }
            totals.n += k
            allWords += words
        }
        guard totals.n > 0 else { return nil }

        struct Scored { let word: String; let accuracy: Int; let error: String; let phonemes: [Phoneme]; let prosody: [String: Any]? }
        let scored: [Scored] = allWords.map { w in
            let pa = w["PronunciationAssessment"] as? [String: Any] ?? [:]
            let phonemes = (w["Phonemes"] as? [[String: Any]] ?? []).compactMap { p -> Phoneme? in
                guard let ph = p["Phoneme"] as? String else { return nil }
                let score = Int(((p["PronunciationAssessment"] as? [String: Any])?["AccuracyScore"] as? Double ?? 100).rounded())
                return score < 70 ? Phoneme(p: ph, score: score) : nil
            }.sorted { $0.score < $1.score }.prefix(2)
            return Scored(
                word: w["Word"] as? String ?? "",
                accuracy: Int((pa["AccuracyScore"] as? Double ?? 0).rounded()),
                error: pa["ErrorType"] as? String ?? "None",
                phonemes: Array(phonemes),
                prosody: (pa["Feedback"] as? [String: Any])?["Prosody"] as? [String: Any]
            )
        }

        let weak = scored
            .filter { $0.accuracy < 80 || $0.error == "Mispronunciation" }
            .sorted { $0.accuracy < $1.accuracy }
            .prefix(5)
            .map { Word(word: $0.word, accuracy: $0.accuracy, error: $0.error, phonemes: $0.phonemes) }

        var issues: [String] = []
        let monotone = scored.contains { s in
            s.error == "Monotone" ||
            (((s.prosody?["Intonation"] as? [String: Any])?["ErrorTypes"] as? [String])?.contains("Monotone") ?? false)
        }
        if monotone { issues.append("monotone delivery, little pitch variation") }
        for s in scored where issues.count < 4 {
            guard let br = s.prosody?["Break"] as? [String: Any], let types = br["ErrorTypes"] as? [String] else { continue }
            func confident(_ key: String) -> Bool { ((br[key] as? [String: Any])?["Confidence"] as? Double ?? 1) >= 0.75 }
            if types.contains("UnexpectedBreak"), confident("UnexpectedBreak") {
                issues.append("unexpected pause before \"\(s.word)\"")
            } else if types.contains("MissingBreak"), confident("MissingBreak") {
                issues.append("missing pause before \"\(s.word)\"")
            }
        }

        func avg(_ v: Double, _ n: Double) -> Int { Int((v / n).rounded()) }
        return PronunciationSummary(
            overall: avg(totals.overall, totals.n),
            accuracy: avg(totals.accuracy, totals.n),
            fluency: avg(totals.fluency, totals.n),
            prosody: totals.prosodyN > 0 ? avg(totals.prosody, totals.prosodyN) : nil,
            words: Array(weak),
            prosodyIssues: issues
        )
    }
}
