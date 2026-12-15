import Foundation

/// Tassonomia degli errori (schema/taxonomy.json, nel bundle). Fonte unica dei 42 id di categoria.
struct Taxonomy: Decodable, Sendable {
    struct Category: Decodable, Sendable, Identifiable, Hashable {
        let id: String
        let group: String
        let mixGroup: String
        let drillFamily: String
        let titleIt: String
        let description: String
    }

    struct ExerciseType: Decodable, Sendable {
        let titleIt: String
        let items: Int
        let minutes: Int
    }

    let categories: [Category]
    let groups: [String: String]
    let exerciseTypes: [String: ExerciseType]
    let drillTable: [String: [String: String]]

    static let shared: Taxonomy = load()

    private static func load() -> Taxonomy {
        if let url = Bundle.main.url(forResource: "taxonomy", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let taxonomy = try? JSONDecoder().decode(Taxonomy.self, from: data) {
            return taxonomy
        }
        return Taxonomy(categories: [], groups: [:], exerciseTypes: [:], drillTable: [:])
    }

    func category(_ id: String) -> Category? { categories.first { $0.id == id } }

    /// Titolo italiano della categoria; se sconosciuta, l'id stesso.
    func titleIt(_ id: String) -> String { category(id)?.titleIt ?? id }

    func groupName(_ group: String) -> String { groups[group] ?? group }

    func mixGroup(_ id: String) -> String { category(id)?.mixGroup ?? "other" }

    /// Tipo di esercizio dalla tabella `drillTable[famiglia][stage]`.
    func exerciseType(category id: String, stage: String) -> String {
        let family = category(id)?.drillFamily ?? "grammar_repeat"
        return drillTable[family]?[stage] ?? "repeat_and_correct"
    }

    func defaultItems(exerciseType: String) -> Int { exerciseTypes[exerciseType]?.items ?? 5 }
}

typealias ErrorCategory = Taxonomy.Category
