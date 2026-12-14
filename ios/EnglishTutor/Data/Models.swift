import Foundation
import SwiftData

/// Una sessione di conversazione. I dati restano sul dispositivo (sync iCloud da attivare con CloudKit).
@Model
final class TutorSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var mode: String = "free"          // free | news | assessment
    var topicTitle: String?
    @Relationship(deleteRule: .cascade) var turns: [Turn] = []

    init(mode: String, topicTitle: String? = nil) {
        self.mode = mode
        self.topicTitle = topicTitle
    }

    var orderedTurns: [Turn] { turns.sorted { $0.index < $1.index } }
}

@Model
final class Turn {
    var index: Int = 0
    var role: String = "user"           // user | assistant
    var content: String = ""
    var pronunciationJSON: Data?        // PronunciationSummary codificato
    var createdAt: Date = Date()
    var session: TutorSession?

    init(index: Int, role: String, content: String, pronunciation: PronunciationSummary? = nil) {
        self.index = index
        self.role = role
        self.content = content
        self.pronunciationJSON = pronunciation.flatMap { try? JSONEncoder().encode($0) }
    }

    var pronunciation: PronunciationSummary? {
        pronunciationJSON.flatMap { try? JSONDecoder().decode(PronunciationSummary.self, from: $0) }
    }
}

/// Risultato di un test di livello (iniziale o periodico), vedi docs/test-di-livello.md.
@Model
final class AssessmentResult {
    var id: UUID = UUID()
    var takenAt: Date = Date()
    var kind: String = "baseline"       // baseline | periodic
    var formId: String = ""
    var rubricVersion: String = ""
    var model: String = ""
    var profileJSON: Data?

    init(kind: String, formId: String, rubricVersion: String, model: String) {
        self.kind = kind
        self.formId = formId
        self.rubricVersion = rubricVersion
        self.model = model
    }
}

@MainActor
final class DataStore {
    static let shared = DataStore()
    let container: ModelContainer

    private init() {
        do {
            container = try ModelContainer(for: TutorSession.self, Turn.self, AssessmentResult.self)
        } catch {
            fatalError("SwiftData non inizializzato: \(error)")
        }
    }
}
