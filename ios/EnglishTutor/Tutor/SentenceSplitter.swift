import Foundation

/// Spezza il testo in arrivo in frasi complete, da mandare subito al TTS.
struct SentenceSplitter {
    private var buffer = ""

    mutating func push(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        let enders: Set<Character> = [".", "!", "?", "…"]
        while let idx = buffer.indices.first(where: { i in
            enders.contains(buffer[i]) && buffer.index(after: i) < buffer.endIndex && buffer[buffer.index(after: i)].isWhitespace
        }) {
            let end = buffer.index(after: idx)
            let sentence = buffer[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { out.append(sentence) }
            buffer = String(buffer[end...])
        }
        return out
    }

    mutating func flush() -> String? {
        defer { buffer = "" }
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }
}
