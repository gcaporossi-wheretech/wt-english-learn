import Foundation
import Observation
import SwiftData

/// Analisi di fine sessione (`POST /api/analyze`): richiesta, salvataggio, aggiornamento del registro,
/// ripresa all'apertura dell'app. Una sessione alla volta.
@MainActor
@Observable
final class AnalysisService {
    static let shared = AnalysisService()

    /// Id delle sessioni in analisi in questo momento (per mostrare "Sto analizzando…").
    private(set) var running: Set<UUID> = []
    /// Ultimo errore per sessione, in italiano (per "Non sono riuscito ad analizzare la sessione").
    private(set) var errors: [UUID: String] = [:]

    private var context: ModelContext { DataStore.shared.container.mainContext }

    private init() {}

    func isRunning(_ session: TutorSession) -> Bool { running.contains(session.id) }

    /// Analizza una sessione: meno di 3 turni utente -> `tooShort` senza chiamare il proxy.
    /// Si usa anche per "Genera adesso" e "Riprova".
    func analyze(_ session: TutorSession) async {
        guard !running.contains(session.id) else { return }
        if session.userTurnCount < 3 {
            session.analysisStatus = "tooShort"
            WeakPointRegistry.shared.recordAbandonedExercise(session: session)
            try? context.save()
            return
        }
        guard let client = ProxyClient.current else {
            session.analysisStatus = "pending"
            errors[session.id] = ProxyError.tokenMissing.localizedDescription
            try? context.save()
            return
        }
        running.insert(session.id)
        errors[session.id] = nil
        session.analysisStatus = "pending"
        try? context.save()
        defer { running.remove(session.id) }

        do {
            let response = try await client.analyze(makeRequest(for: session))
            session.analysisJSON = try JSONEncoder().encode(response.review)
            session.analysisModel = response.meta.model
            session.analysisStatus = "done"
            try? context.save()
            WeakPointRegistry.shared.record(review: response.review, session: session)
        } catch {
            let e = ProxyError.from(error)
            if e.kind == .tooShort {
                session.analysisStatus = "tooShort"
                WeakPointRegistry.shared.recordAbandonedExercise(session: session)
            } else {
                session.analysisStatus = "failed"
                errors[session.id] = e.localizedDescription
            }
            try? context.save()
        }
    }

    /// All'apertura dell'app: rilancia le sessioni chiuse con analisi `pending` o `failed`, una dopo l'altra.
    func resumePending() async {
        let sessions = (try? context.fetch(FetchDescriptor<TutorSession>())) ?? []
        let todo = sessions
            .filter { $0.endedAt != nil && ($0.analysisStatus == "pending" || $0.analysisStatus == "failed") }
            .sorted { $0.startedAt < $1.startedAt }
        for s in todo { await analyze(s) }
    }

    private func makeRequest(for session: TutorSession) -> AnalyzeRequest {
        let registry = WeakPointRegistry.shared
        var exercise: AnalyzeRequest.ExerciseInfo?
        var active: [AnalyzeRequest.ActivePoint]
        if session.mode == "exercise", let rec = session.exerciseRecord {
            exercise = .init(exerciseType: rec.exerciseType, stage: rec.stage, items: rec.items)
            let label = registry.activePoints().first { $0.key == rec.weakPointKey }?.label
                ?? rec.weakPointKey.split(separator: "/").last.map(String.init) ?? rec.weakPointKey
            active = [.init(key: rec.weakPointKey, label: String(label.prefix(80)))]
        } else {
            active = registry.activePointsForAnalysis()
        }
        let turns = session.orderedTurns.suffix(400).map {
            AnalyzeRequest.TurnItem(
                index: $0.index, role: $0.role, content: String($0.content.prefix(6000)),
                pronunciation: $0.role == "user" ? $0.pronunciation : nil
            )
        }
        return AnalyzeRequest(
            mode: session.mode,
            topic: session.mode == "exercise" ? nil : session.topicTitle.map { String($0.prefix(120)) },
            exercise: exercise,
            activePoints: active,
            knownPatterns: registry.knownPatterns(),
            turns: Array(turns)
        )
    }
}
