import Foundation

// Tipi Codable dei JSON del proxy (docs/contratti.md). Nomi camelCase su tutto il filo.

// MARK: - Livello e temi

struct LevelProfile: Codable, Sendable, Equatable {
    let overall: String                 // A2 ... C2
    let startSpeed: String              // slow | normal | fast
    let vocabularyComplexity: String    // b1 | b2 | c1
    let pronunciationEmphasis: String   // low | medium | high
}

// MARK: - /api/exercise

struct ExerciseSpec: Codable, Sendable, Equatable {
    struct Example: Codable, Sendable, Equatable { let said: String; let target: String }
    let weakPoint: String
    let category: String
    let exerciseType: String
    let stage: String
    let items: Int
    let examples: [Example]
    let modelSentences: [String]
}

/// Salvato in `TutorSession.exerciseJSON`.
struct ExerciseRecord: Codable, Sendable, Equatable {
    let weakPointKey: String
    let exerciseType: String
    let stage: String
    let items: Int
}

// MARK: - /api/analyze

struct AnalyzeRequest: Encodable, Sendable {
    struct ExerciseInfo: Encodable, Sendable { let exerciseType: String; let stage: String; let items: Int }
    struct ActivePoint: Encodable, Sendable { let key: String; let label: String }
    struct TurnItem: Encodable, Sendable {
        let index: Int
        let role: String
        let content: String
        let pronunciation: PronunciationSummary?
    }

    let mode: String            // free | news | exercise
    let topic: String?
    let exercise: ExerciseInfo?
    let activePoints: [ActivePoint]
    let knownPatterns: [String]
    let turns: [TurnItem]

    private enum CodingKeys: String, CodingKey { case mode, topic, exercise, activePoints, knownPatterns, turns }

    /// `topic` ed `exercise` escono come `null` esplicito, come nel contratto.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(topic, forKey: .topic)
        try c.encode(exercise, forKey: .exercise)
        try c.encode(activePoints, forKey: .activePoints)
        try c.encode(knownPatterns, forKey: .knownPatterns)
        try c.encode(turns, forKey: .turns)
    }
}

struct SessionReview: Codable, Sendable, Equatable {
    struct Correction: Codable, Sendable, Equatable, Identifiable {
        let turnIndex: Int
        let original: String
        let corrected: String
        let category: String
        let pattern: String
        let patternLabel: String
        let explanation: String
        let explanationIt: String?
        let severity: String            // high | medium | low
        let confidence: String
        let occurrencesInSession: Int
        let ipa: String?
        let practiceSentence: String
        var id: String { "\(turnIndex)|\(category)/\(pattern)|\(original)" }
        var key: String { "\(category)/\(pattern)" }
    }

    struct ReviewPriority: Codable, Sendable, Equatable {
        let category: String
        let pattern: String
        let advice: String
    }

    struct VocabularyUsed: Codable, Sendable, Equatable { let expression: String; let quote: String }
    struct ExpressionToLearn: Codable, Sendable, Equatable { let expression: String; let meaning: String; let insteadOf: String }
    struct PronunciationFocus: Codable, Sendable, Equatable {
        let target: String
        let category: String
        let ipa: String
        let evidence: String
    }

    struct PointCheck: Codable, Sendable, Equatable {
        let key: String
        let status: String              // error_seen | used_correctly | no_opportunity
        let evidence: String?
    }

    struct Summary: Codable, Sendable, Equatable {
        let topics: [String]
        let overallComment: String
        let strengths: [String]
        let reviewPriorities: [ReviewPriority]
        let vocabularyUsedWell: [VocabularyUsed]
        let expressionsToLearn: [ExpressionToLearn]
        let pronunciationFocus: [PronunciationFocus]
        let deliveryComment: String?
        let activePointsCheck: [PointCheck]
        let nextSessionSuggestion: String
    }

    struct ExerciseResult: Codable, Sendable, Equatable {
        let itemsAttempted: Int
        let firstAttemptCorrect: Int
        let correctAfterHelp: Int
        let notCorrected: Int
    }

    let corrections: [Correction]
    let summary: Summary
    let exerciseResult: ExerciseResult
}

struct AnalyzeResponse: Decodable, Sendable {
    struct Meta: Decodable, Sendable {
        let model: String
        let promptVersion: String?
    }
    let review: SessionReview
    let meta: Meta
}

// MARK: - /api/assess

struct AssessRequest: Codable, Sendable, Equatable {
    struct ReadingItem: Codable, Sendable, Equatable {
        let id: String
        let pronunciation: PronunciationSummary?
    }
    struct ReadingSection: Codable, Sendable, Equatable { var items: [ReadingItem] }

    struct SpeakingTask: Codable, Sendable, Equatable {
        let id: String
        let durationSeconds: Double
        let transcript: String
        let pronunciation: PronunciationSummary?
    }
    struct SpeakingSection: Codable, Sendable, Equatable { var tasks: [SpeakingTask] }

    struct ClosedAnswer: Codable, Sendable, Equatable {
        let id: String
        let chosen: String?             // A | B | C | null
        let correct: Bool

        private enum CodingKeys: String, CodingKey { case id, chosen, correct }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(chosen, forKey: .chosen)   // null esplicito
            try c.encode(correct, forKey: .correct)
        }
    }
    struct ListeningPassage: Codable, Sendable, Equatable {
        let id: String
        let closed: [ClosedAnswer]
        let openTranscript: String
        /// true se ha riascoltato il brano (una volta, v2); nil nei test salvati con la v1. È un'informazione per Opus, non una penalità.
        var replayed: Bool?
    }
    struct ListeningSection: Codable, Sendable, Equatable { var passages: [ListeningPassage] }

    struct GrammarAnswer: Codable, Sendable, Equatable { let id: String; let transcript: String }
    struct GrammarSection: Codable, Sendable, Equatable { var items: [GrammarAnswer] }

    struct ComputedPronunciation: Codable, Sendable, Equatable {
        let index: Double
        let level: String
        let reading: Double?
        let speaking: Double?
    }
    struct ComputedFluency: Codable, Sendable, Equatable { let score: Double; let level: String }
    struct ComputedListening: Codable, Sendable, Equatable {
        let weightedClosed: Double
        let level: String
        let closedCorrect: [Int]
    }
    struct Computed: Codable, Sendable, Equatable {
        var pronunciation: ComputedPronunciation?
        var azureFluency: ComputedFluency?
        var listening: ComputedListening?
    }

    var formId: String
    var kind: String                    // baseline | periodic
    var reading: ReadingSection?
    var speaking: SpeakingSection?
    var listening: ListeningSection?
    var grammar: GrammarSection?
    var computed: Computed?
}

struct AssessmentProfile: Codable, Sendable, Equatable {
    /// level e value sono nil quando l'area non è valutabile (il proxy trasforma "n/a" in null).
    struct Criterion: Codable, Sendable, Equatable {
        let level: String?
        let value: Double?
        let evidence: String?
    }
    struct Areas: Codable, Sendable, Equatable {
        let pronunciation: Criterion
        let fluency: Criterion
        let grammar: Criterion
        let lexis: Criterion
        let listening: Criterion
    }
    struct Overall: Codable, Sendable, Equatable { let level: String?; let value: Double? }
    struct SpeakingCriteria: Codable, Sendable, Equatable {
        let range: Criterion
        let grammaticalAccuracy: Criterion
        let fluencyCoherence: Criterion
        let interaction: Criterion
        let professionalLexis: Criterion
    }
    struct TaskScores: Codable, Sendable, Equatable {
        let range: Double?
        let grammaticalAccuracy: Double?
        let fluencyCoherence: Double?
        let interaction: Double?
        let professionalLexis: Double?
    }
    struct TaskResult: Codable, Sendable, Equatable {
        let taskId: String
        let insufficient: Bool
        let scores: TaskScores
    }
    struct Speaking: Codable, Sendable, Equatable {
        let criteria: SpeakingCriteria
        let tasks: [TaskResult]
    }
    struct ItemScore: Codable, Sendable, Equatable {
        let id: String
        let score: Double
        let note: String?
        let pattern: String?
    }
    struct ListeningOpenScore: Codable, Sendable, Equatable { let id: String; let score: Double }
    struct ActiveWeakPoint: Codable, Sendable, Equatable {
        let category: String
        let pattern: String
        let patternLabel: String
        let exampleOriginal: String
        let exampleCorrected: String
        let severity: String
        let practiceSentence: String
        var key: String { "\(category)/\(pattern)" }
    }
    struct CriticalSound: Codable, Sendable, Equatable {
        let ipa: String
        let words: [String]
        let category: String
    }
    struct TutorAdvice: Codable, Sendable, Equatable {
        let startSpeed: String
        let vocabularyComplexity: String
        let pronunciationEmphasis: String
        let notes: String?
    }
    struct Reliability: Codable, Sendable, Equatable {
        let flags: [String]
        let insufficientSections: [String]
    }

    let areas: Areas
    let overall: Overall
    let speaking: Speaking
    let itemScores: [ItemScore]
    let listeningOpenScores: [ListeningOpenScore]
    let activeWeakPoints: [ActiveWeakPoint]
    let criticalSounds: [CriticalSound]
    let tutorAdvice: TutorAdvice
    let reliability: Reliability
}

struct AssessResponse: Decodable, Sendable {
    struct Meta: Decodable, Sendable {
        let model: String
        let rubricVersion: String
        let promptVersion: String?
        let formId: String?
        let formVersion: Int?
    }
    let profile: AssessmentProfile
    let meta: Meta
}

/// Grezzi calcolati dall'app, salvati in `AssessmentResult.rawMetricsJSON`.
struct RawMetrics: Codable, Sendable, Equatable {
    struct Reading: Codable, Sendable, Equatable {
        let accuracy: Double?
        let fluency: Double?
        let completeness: Double?
        let prosody: Double?
    }
    struct Speaking: Codable, Sendable, Equatable {
        let accuracy: Double?
        let fluency: Double?
        let prosody: Double?
    }
    var reading: Reading?
    var speaking: Speaking?
    var listeningClosedPercent: Double?
    var gramItemsPercent: Double?
    var lexisItemsPercent: Double?
    var listeningOpenPercent: Double?
}

// MARK: - Ping e forme

struct PingResponse: Decodable, Sendable {
    let ok: Bool
    let dialogModel: String?
    let analysisModel: String?
    let tts: String?
    let pronunciation: Bool?
    let ttsVoices: Bool?
}

struct FormsListResponse: Decodable, Sendable {
    struct Info: Decodable, Sendable, Equatable {
        let formId: String
        let version: Int
        let purpose: String
    }
    let forms: [Info]
    let voices: [String]
}

/// Una forma del test (assessment/forms/<formId>.json). I campi non usati dall'app si ignorano.
struct AssessmentForm: Codable, Sendable, Equatable {
    struct ReadingItem: Codable, Sendable, Equatable {
        let id: String
        let focus: String?
        let targets: [String]?
        let text: String
    }
    struct Reading: Codable, Sendable, Equatable {
        let sentences: [ReadingItem]
        let paragraph: ReadingItem
    }
    struct SpeakingTask: Codable, Sendable, Equatable {
        let id: String
        let type: String
        let prompt: String
        let prepSeconds: Int
        let maxSeconds: Int
        let criteria: [String]
        /// Traccia ("You can talk about"): 2-3 punti mostrati a schermo. Assente nelle forme v1.
        let outline: [String]?
    }
    struct Speaking: Codable, Sendable, Equatable { let tasks: [SpeakingTask] }
    struct Option: Codable, Sendable, Equatable, Identifiable {
        let key: String
        let text: String
        var id: String { key }
    }
    struct Question: Codable, Sendable, Equatable {
        let id: String
        let text: String
        let options: [Option]
        let answer: String
    }
    struct OpenQuestion: Codable, Sendable, Equatable {
        let id: String
        let text: String
        let criteria: [String]
    }
    struct Passage: Codable, Sendable, Equatable {
        let id: String
        let kind: String
        let targetLevel: String?
        let voice: String
        let accent: String?
        let speed: String               // slow | normal | fast (il test iniziale usa solo slow e normal)
        let text: String
        let questions: [Question]
        let open: OpenQuestion
    }
    struct Listening: Codable, Sendable, Equatable { let passages: [Passage] }
    struct GrammarItem: Codable, Sendable, Equatable {
        let id: String
        let type: String
        let category: String
        let instruction: String
        let prompt: String
        let expected: String
        let accept: [String]
        let typicalError: String?
    }
    struct Grammar: Codable, Sendable, Equatable { let items: [GrammarItem] }

    let formId: String
    let version: Int
    let purpose: String
    let reading: Reading
    let speaking: Speaking
    let listening: Listening
    let grammar: Grammar
}
