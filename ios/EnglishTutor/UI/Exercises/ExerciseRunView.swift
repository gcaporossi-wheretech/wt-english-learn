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
            VStack {
                Spacer()
                ErrorPanel(
                    kind: engine.errorKind,
                    message: message,
                    onRetry: { router.startExercise(proposal) },
                    secondaryTitle: "Chiudi",
                    onSecondary: { router.closeCover() }
                )
                Spacer()
            }
            .padding(.horizontal, 16)
        } else {
            VStack(spacing: 16) {
                header
                promptCard
                Spacer(minLength: 0)
                VoiceStateIndicator(state: engine.state, level: engine.inputLevel, size: 120)
                Text(stateLabel)
                    .font(.callout)
                    .foregroundStyle(AppColor.fg)
                    .multilineTextAlignment(.center)
                controls
            }
            .padding(16)
        }
    }

    private var header: some View {
        let current: Int = min(answered + 1, max(proposal.items, 1))
        return VStack(spacing: 8) {
            Text(proposal.categoryTitleIt)
                .font(.footnote)
                .foregroundStyle(AppColor.fgMuted)
                .lineLimit(1)
            StepIndicator(current: current, total: max(proposal.items, 1), label: "Giro \(current) di \(proposal.items)")
        }
    }

    private var promptCard: some View {
        ScrollView {
            Text(currentPrompt.isEmpty ? "Il tutor sta per cominciare…" : currentPrompt)
                .font(.title2)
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
        VStack(spacing: 12) {
            BigActionButton(title: "Salta", systemImage: "forward.fill", kind: .secondary) {
                Task { await engine.sendUserText("Skip this one, please.") }
            }
            .disabled(!canSkip)
            .accessibilityHint("Passa al prossimo esercizio")
            controlsRow
        }
    }

    private var controlsRow: some View {
        AdaptiveStack(spacing: 16) {
            if engine.state == .paused {
                BigActionButton(title: "Riprendi", systemImage: "play.fill") {
                    Task { await engine.resume() }
                }
            } else {
                BigActionButton(title: "Pausa", systemImage: "pause.fill", kind: .secondary) {
                    engine.pause()
                }
            }
            BigActionButton(title: "Esci", systemImage: "xmark", kind: .destructive) {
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
