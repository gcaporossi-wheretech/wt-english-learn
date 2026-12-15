import Foundation
import SwiftData

/// Stati di `TutorSession.analysisStatus`.
enum AnalysisStatus: String, Sendable {
    case none, pending, done, failed, tooShort
}

/// Una sessione di conversazione. I dati restano sul dispositivo (sync iCloud da attivare con CloudKit).
@Model
final class TutorSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var mode: String = "free"          // free | news | exercise
    var topicTitle: String?
    var endedAt: Date?
    var analysisStatus: String = "none" // none | pending | done | failed | tooShort
    var analysisJSON: Data?             // `review` di /api/analyze, grezzo
    var analysisModel: String?
    var exerciseJSON: Data?             // ExerciseRecord, solo mode = exercise
    @Relationship(deleteRule: .cascade) var turns: [Turn] = []

    init(mode: String, topicTitle: String? = nil) {
        self.mode = mode
        self.topicTitle = topicTitle
    }

    var orderedTurns: [Turn] { turns.sorted { $0.index < $1.index } }
    var userTurnCount: Int { turns.filter { $0.role == "user" }.count }
    var analysisState: AnalysisStatus { AnalysisStatus(rawValue: analysisStatus) ?? .none }
    var duration: TimeInterval? { endedAt.map { $0.timeIntervalSince(startedAt) } }
    var review: SessionReview? { analysisJSON.flatMap { try? JSONDecoder().decode(SessionReview.self, from: $0) } }
    var exerciseRecord: ExerciseRecord? { exerciseJSON.flatMap { try? JSONDecoder().decode(ExerciseRecord.self, from: $0) } }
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

/// Una voce del registro degli errori ricorrenti (docs/contratti.md §11, §12). Una per `categoria/pattern`:
/// l'unicità di `key` è garantita da `WeakPointRegistry` (cerca prima di creare).
@Model
final class WeakPoint {
    var key: String = ""
    var category: String = ""
    var pattern: String = ""
    var label: String = ""
    var status: String = "candidate"    // candidate | active | monitoring | dormant | resolved
    var stage: String = "controlled"    // controlled | guided | free
    var activeSince: Date?
    var lastExerciseAt: Date?
    var lastSeenAt: Date?
    var userOverride: String?           // active | inactive | nil
    var userOverrideAt: Date?           // aggiunto rispetto al contratto: serve a far cadere l'override
    var score: Double = 0               // punteggio dell'ultimo ricalcolo (per ordinare con @Query)
    @Relationship(deleteRule: .cascade) var occurrences: [ErrorOccurrence] = []
    @Relationship(deleteRule: .cascade) var checks: [PointCheck] = []

    init(key: String, category: String, pattern: String, label: String) {
        self.key = key
        self.category = category
        self.pattern = pattern
        self.label = label
    }

    var isActive: Bool { status == "active" }
}

@Model
final class ErrorOccurrence {
    var id: UUID = UUID()
    var sessionId: UUID = UUID()        // sessione o test
    var date: Date = Date()
    var source: String = "session"      // session | exercise | assessment
    var count: Int = 1
    var maxSeverity: String = "medium"  // high | medium | low
    var original: String = ""
    var corrected: String = ""
    var practiceSentence: String = ""
    var explanation: String = ""
    var ipa: String?
    var turnIndex: Int?
    var weakPoint: WeakPoint?

    init(sessionId: UUID, date: Date, source: String, count: Int, maxSeverity: String,
         original: String, corrected: String, practiceSentence: String, explanation: String,
         ipa: String?, turnIndex: Int?) {
        self.sessionId = sessionId
        self.date = date
        self.source = source
        self.count = count
        self.maxSeverity = maxSeverity
        self.original = original
        self.corrected = corrected
        self.practiceSentence = practiceSentence
        self.explanation = explanation
        self.ipa = ipa
        self.turnIndex = turnIndex
    }
}

@Model
final class PointCheck {
    var id: UUID = UUID()
    var sessionId: UUID = UUID()
    var date: Date = Date()
    var status: String = "no_opportunity"   // error_seen | used_correctly | no_opportunity
    var evidence: String?
    var weakPoint: WeakPoint?

    init(sessionId: UUID, date: Date, status: String, evidence: String?) {
        self.sessionId = sessionId
        self.date = date
        self.status = status
        self.evidence = evidence
    }
}

/// Esito di un esercizio a voce. `itemsAttempted = 0`: analisi fallita o esercizio abbandonato.
@Model
final class ExerciseAttempt {
    var id: UUID = UUID()
    var date: Date = Date()
    var sessionId: UUID = UUID()
    var weakPointKey: String = ""
    var exerciseType: String = ""
    var stage: String = "controlled"
    var itemsAttempted: Int = 0
    var firstAttemptCorrect: Int = 0
    var correctAfterHelp: Int = 0
    var notCorrected: Int = 0

    init(date: Date, sessionId: UUID, weakPointKey: String, exerciseType: String, stage: String,
         itemsAttempted: Int, firstAttemptCorrect: Int, correctAfterHelp: Int, notCorrected: Int) {
        self.date = date
        self.sessionId = sessionId
        self.weakPointKey = weakPointKey
        self.exerciseType = exerciseType
        self.stage = stage
        self.itemsAttempted = itemsAttempted
        self.firstAttemptCorrect = firstAttemptCorrect
        self.correctAfterHelp = correctAfterHelp
        self.notCorrected = notCorrected
    }
}

/// Risultato di un test di livello (iniziale o periodico), vedi docs/test-di-livello.md.
@Model
final class AssessmentResult {
    var id: UUID = UUID()
    var takenAt: Date = Date()          // data di completamento
    var kind: String = "baseline"       // baseline | periodic
    var formId: String = ""
    var formVersion: Int = 1
    var rubricVersion: String = ""
    var scoringVersion: String = ""
    var model: String = ""
    var status: String = "inProgress"   // inProgress | completed
    var nextSection: Int = 1            // 1-4 da fare; 5 = tutte fatte
    var startedAt: Date = Date()
    var requestJSON: Data?              // AssessRequest accumulato per sezione, senza `computed`
    var computedJSON: Data?             // AssessRequest.Computed
    var rawMetricsJSON: Data?           // RawMetrics
    var profileJSON: Data?              // AssessmentProfile

    init(kind: String, formId: String, formVersion: Int = 1) {
        self.kind = kind
        self.formId = formId
        self.formVersion = formVersion
    }

    var isCompleted: Bool { status == "completed" }
    var profile: AssessmentProfile? { profileJSON.flatMap { try? JSONDecoder().decode(AssessmentProfile.self, from: $0) } }
    var rawMetrics: RawMetrics? { rawMetricsJSON.flatMap { try? JSONDecoder().decode(RawMetrics.self, from: $0) } }
    /// Un test fermo da più di 7 giorni si propone come "Ricomincia".
    func isStale(now: Date = Date()) -> Bool { status == "inProgress" && now.timeIntervalSince(startedAt) > 7 * 86400 }
}

/// Rumore di misura per metrica, calcolato dalla coppia di test iniziali (didattica §5.5). Al massimo una riga.
@Model
final class NoiseCalibration {
    var computedAt: Date = Date()
    var metricsJSON: Data = Data()      // { "<metrica>": rumore }
    var rubricVersion: String = ""
    var scoringVersion: String = ""
    var model: String = ""

    init(computedAt: Date, metricsJSON: Data, rubricVersion: String, scoringVersion: String, model: String) {
        self.computedAt = computedAt
        self.metricsJSON = metricsJSON
        self.rubricVersion = rubricVersion
        self.scoringVersion = scoringVersion
        self.model = model
    }

    var metrics: [String: Double] { (try? JSONDecoder().decode([String: Double].self, from: metricsJSON)) ?? [:] }
}

@MainActor
final class DataStore {
    static let shared = DataStore()
    let container: ModelContainer

    var context: ModelContext { container.mainContext }

    private init() {
        do {
            if UITestOptions.sampleData {
                // Solo prove automatiche (`-uiTestSampleData`): archivio in memoria con dati d'esempio.
                let memory = try ModelContainer(
                    for: TutorSession.self, Turn.self, AssessmentResult.self,
                    WeakPoint.self, ErrorOccurrence.self, PointCheck.self,
                    ExerciseAttempt.self, NoiseCalibration.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
                UITestSupport.seed(into: memory.mainContext)
                container = memory
            } else {
                container = try ModelContainer(
                    for: TutorSession.self, Turn.self, AssessmentResult.self,
                    WeakPoint.self, ErrorOccurrence.self, PointCheck.self,
                    ExerciseAttempt.self, NoiseCalibration.self
                )
            }
        } catch {
            fatalError("SwiftData non inizializzato: \(error)")
        }
    }
}
