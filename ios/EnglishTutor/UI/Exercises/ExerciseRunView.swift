import SwiftUI
import UIKit

/// Esercizio a voce a schermo intero. La consegna è l'ultima frase del tutor; il tutor la dice comunque.
struct ExerciseRunView: View {
    let proposal: ExerciseProposal

    @Environment(ConversationEngine.self) private var engine
    @Environment(AppRouter.self) private var router
    @AppStorage(SettingsKey.hapticsEnabled) private var haptics = true

    @State private var showExitDialog = false
    @State private var finishedSession: TutorSession?

    var body: some View {
        Group {
            if let finished = finishedSession {
                ExerciseResultView(
                    session: finished,
                    proposal: proposal,
                    onRepeat: { router.startExercise(proposal) },
                    onDone: { router.closeCover() },
                    onRepeatErrors: { (errorsProposal: ExerciseProposal) in router.startExercise(errorsProposal) }
                )
            } else {
                runningContent
            }
        }
        .screenBackground()
        .onChange(of: engine.exerciseFinished) { _, finished in
            if finished { finishedSession = engine.lastEndedSession }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var turns: [Turn] { engine.session?.orderedTurns ?? [] }

    /// Giri già risposti: il primo turno dell'utente è "I'm ready".
    private var answered: Int {
        max((engine.session?.userTurnCount ?? 0) - 1, 0)
    }

    private var currentPrompt: String {
        turns.last(where: { $0.role == "assistant" })?.content ?? ""
    }

    @ViewBuilder
    private var runningContent: some View {
        if case .error(let message) = engine.state {
            ScrollView {
                ErrorPanel(
                    kind: engine.errorKind,
                    message: message,
                    onRetry: { router.startExercise(proposal) },
                    secondaryTitle: "Chiudi",
                    onSecondary: { router.closeCover() }
                )
                .padding(.top, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.horizontal, AppMetric.margin)
        } else {
            VStack(spacing: 10) {
                header
                promptCard.layoutPriority(1)
                HStack(spacing: 12) {
                    VoiceStateIndicator(state: engine.state, level: engine.inputLevel, size: AppMetric.voiceIndicator)
                    Text(stateLabel)
                        .appFont(.callout, weight: .semibold)
                        .foregroundStyle(AppColor.fg)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                controls
            }
            .padding(.horizontal, AppMetric.margin)
            .padding(.vertical, 8)
        }
    }

    private var header: some View {
        let current: Int = min(answered + 1, max(proposal.items, 1))
        return VStack(spacing: 6) {
            Text(proposal.categoryTitleIt)
                .appFont(.footnote)
                .foregroundStyle(AppColor.fgMuted)
                .multilineTextAlignment(.center)
            StepIndicator(current: current, total: max(proposal.items, 1), label: "Giro \(current) di \(proposal.items)")
        }
    }

    private var promptCard: some View {
        ScrollView {
            Text(currentPrompt.isEmpty ? "Il tutor sta per cominciare…" : currentPrompt)
                .appFont(.title3)
                .foregroundStyle(AppColor.fg)
                .englishText()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(currentPrompt.isEmpty ? "Il tutor sta per cominciare" : currentPrompt)
        }
        .cardStyle()
    }

    private var stateLabel: String {
        switch engine.state {
        case .idle, .starting: return "Preparo il microfono…"
        case .listening: return "Ti ascolto"
        case .thinking: return "Il tutor sta pensando…"
        case .speaking: return "Parla il tutor"
        case .paused: return "In pausa"
        case .error(let message): return message
        }
    }

    private var canSkip: Bool {
        engine.state == .listening || engine.state == .speaking
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if engine.state == .paused {
                BigActionButton(title: "Riprendi", systemImage: "play.fill", compact: true) {
                    Task { await engine.resume() }
                }
            } else {
                BigActionButton(title: "Pausa", systemImage: "pause.fill", kind: .secondary, compact: true) {
                    engine.pause()
                }
            }
            BigActionButton(title: "Salta", systemImage: "forward.fill", kind: .secondary, compact: true) {
                Task { await engine.sendUserText("Skip this one, please.") }
            }
            .disabled(!canSkip)
            .accessibilityHint("Passa al prossimo esercizio")
            BigActionButton(title: "Esci", systemImage: "xmark", kind: .destructive, compact: true) {
                showExitDialog = true
            }
        }
        .confirmationDialog("Esci dall'esercizio", isPresented: $showExitDialog, titleVisibility: .visible) {
            Button("Esci e salva") {
                engine.stop()
                router.closeCover()
            }
            Button("Esci senza salvare", role: .destructive) {
                engine.discardAndStop()
                router.closeCover()
            }
            Button("Continua", role: .cancel) {}
        }
    }
}
