import Observation
import SwiftUI

enum AppTab: Hashable {
    case talk, exercises, sessions, progress
}

/// Coordina schede e schermate a tutto schermo (conversazione, esercizio, riepilogo, test, onboarding).
/// Una sola `fullScreenCover` sulla vista radice: il contenuto cambia passando da una fase all'altra.
@MainActor
@Observable
final class AppRouter {
    enum Cover {
        case onboarding
        case conversation
        case exercise(ExerciseProposal)
        case summary(TutorSession)
        case assessment
    }

    var selectedTab: AppTab = UITestOptions.initialTab ?? AppTab.talk
    var cover: Cover?
    /// Cambia a ogni presentazione, per ricreare lo stato delle viste a schermo intero.
    private(set) var coverGeneration = 0
    private(set) var lastTopic: ProxyClient.Topic?
    private(set) var assessmentRestart = false

    init() {
        if !AppSettings.onboardingDone && !UITestOptions.skipOnboarding { cover = .onboarding }
    }

    private func present(_ newCover: Cover) {
        coverGeneration += 1
        cover = newCover
    }

    func closeCover() {
        cover = nil
    }

    // MARK: Conversazione

    /// `topic == nil` e `useDefault` vero: segue l'impostazione "Quando avvio una chiacchierata".
    func startConversation(topic: ProxyClient.Topic?, useDefault: Bool = false) {
        lastTopic = topic
        present(.conversation)
        Task {
            if useDefault {
                await ConversationEngine.shared.startDefault()
            } else {
                await ConversationEngine.shared.start(topic: topic)
            }
        }
    }

    /// Riavvio dopo un errore all'avvio.
    func restartConversation() {
        Task { await ConversationEngine.shared.start(topic: lastTopic) }
    }

    /// Chiude la conversazione. Con `summarize` apre il riepilogo se la sessione ha almeno un turno.
    func endConversation(summarize: Bool) {
        let engine = ConversationEngine.shared
        var canSummarize = false
        if let s = engine.session, s.endedAt == nil, !s.turns.isEmpty { canSummarize = true }
        if engine.state != .idle { engine.stop() }
        if summarize, canSummarize, let ended = engine.lastEndedSession {
            showSummary(ended)
        } else {
            closeCover()
        }
    }

    func showSummary(_ session: TutorSession) {
        present(.summary(session))
    }

    // MARK: Esercizio

    func startExercise(_ proposal: ExerciseProposal) {
        present(.exercise(proposal))
        Task { await ConversationEngine.shared.startExercise(proposal) }
    }

    // MARK: Test di livello

    func openAssessment(restart: Bool = false) {
        assessmentRestart = restart
        present(.assessment)
    }
}
