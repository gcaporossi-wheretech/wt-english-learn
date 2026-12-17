import SwiftUI

/// Cover del test di livello: introduzione, sezioni, errori, calcolo del profilo e risultato.
struct AssessmentFlowView: View {
    @Environment(AppRouter.self) private var router
    @State private var engine = AssessmentEngine.shared
    @State private var started = false
    @State private var showExitDialog = false
    @State private var showReminderAlert = false
    @AppStorage("reminderPromptShown") private var reminderPromptShown = false
    @AppStorage(SettingsKey.hapticsEnabled) private var haptics = true

    var body: some View {
        VStack(spacing: 0) {
            topBar
            phaseContent
        }
        .screenBackground()
        .onAppear {
            if engine.phase == .completed { engine.finish() }
            started = engine.phase != .idle
        }
        .onChange(of: engine.phase) { _, new in
            if new == .completed {
                AppSettings.onboardingDone = true
                maybeAskReminder()
            }
        }
        .sensoryFeedback(trigger: engine.activity) { (_: AssessmentEngine.Activity, new: AssessmentEngine.Activity) -> SensoryFeedback? in
            (new == .listening && haptics) ? SensoryFeedback.impact(flexibility: .soft) : nil
        }
        .confirmationDialog("Esci dal test", isPresented: $showExitDialog, titleVisibility: .visible) {
            Button("Salva e riprendi dopo") { exitSaving() }
            Button("Annulla il test", role: .destructive) {
                engine.exit(save: false)
                router.closeCover()
            }
            Button("Continua", role: .cancel) {}
        }
        .alert("Vuoi un promemoria ogni \(AppSettings.reminderWeeks) settimane per rifare il test?", isPresented: $showReminderAlert) {
            Button("Sì, ricordamelo") { enableReminder() }
            Button("No, grazie", role: .cancel) {}
        }
    }

    // MARK: Barra in alto

    private var showsSteps: Bool {
        switch engine.phase {
        case .intro, .running, .sectionError: return true
        default: return false
        }
    }

    private var showsExit: Bool {
        if !started { return true }
        switch engine.phase {
        case .preparing, .computing, .completed: return false
        default: return true
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            if showsSteps {
                StepIndicator(current: min(max(engine.section, 1), 4), total: 4, label: sectionLabel)
            } else {
                Spacer()
            }
            if showsExit {
                Button(started ? "Esci" : "Chiudi") { exitTapped() }
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.horizontal, AppMetric.margin)
        .padding(.vertical, 4)
    }

    private var sectionLabel: String {
        let n: Int = min(max(engine.section, 1), 4)
        let title: String = AssessmentEngine.sections[n - 1].title
        return "Sezione \(n) di 4 · \(title)"
    }

    private func exitTapped() {
        if !started || engine.phase == .idle {
            closeFlow()
        } else {
            showExitDialog = true
        }
    }

    private func exitSaving() {
        engine.exit(save: true)
        router.closeCover()
    }

    private func closeFlow() {
        if engine.phase != .idle { engine.exit(save: true) }
        router.closeCover()
    }

    // MARK: Contenuto

    private func start(restart: Bool) {
        started = true
        Task { await engine.prepare(restart: restart) }
    }

    @ViewBuilder
    private var phaseContent: some View {
        if !started && engine.phase == .idle {
            AssessmentIntroView(onStart: { (restart: Bool) in start(restart: restart) })
        } else {
            switch engine.phase {
            case .idle:
                AssessmentIntroView(onStart: { (restart: Bool) in start(restart: restart) })
            case .preparing:
                progress("Preparo il test…")
            case .intro(let section):
                AssessmentSectionIntroView(section: section) { engine.beginSection() }
            case .running:
                AssessmentSectionView(engine: engine)
            case .sectionError(let message):
                centered {
                    ErrorPanel(kind: engine.errorKind, message: message,
                               onRetry: { engine.retrySection() },
                               secondaryTitle: "Esci e riprendi dopo", onSecondary: { exitSaving() })
                }
            case .computing:
                progress("Sto preparando il tuo profilo…")
            case .profileFailed(let message):
                centered {
                    ErrorPanel(kind: engine.errorKind,
                               message: "Non sono riuscito a calcolare il profilo. Le tue risposte sono salvate. \(message)",
                               onRetry: { engine.retryProfile() },
                               secondaryTitle: "Esci", onSecondary: { exitSaving() })
                }
            case .failed(let message):
                centered {
                    ErrorPanel(kind: engine.errorKind, message: message,
                               onRetry: { start(restart: false) },
                               secondaryTitle: "Chiudi", onSecondary: { closeFlow() })
                }
            case .completed:
                completedContent
            }
        }
    }

    @ViewBuilder
    private var completedContent: some View {
        if let result = engine.completedResult {
            AssessmentProfileView(result: result, isFresh: true, onPrimary: { finishTapped(result) })
        } else {
            progress("Sto preparando il tuo profilo…")
        }
    }

    private func finishTapped(_ result: AssessmentResult) {
        let wasBaseline: Bool = result.kind == "baseline"
        engine.finish()
        if wasBaseline {
            router.startConversation(topic: nil)
        } else {
            router.closeCover()
        }
    }

    private func progress(_ text: String) -> some View {
        centered {
            ProgressView()
            Text(text).appFont(.callout).foregroundStyle(AppColor.fgMuted).multilineTextAlignment(.center)
        }
    }

    private func centered<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                inner()
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
            .padding(AppMetric.margin)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Promemoria

    private func maybeAskReminder() {
        guard !reminderPromptShown, !AppSettings.reminderEnabled else { return }
        reminderPromptShown = true
        showReminderAlert = true
    }

    private func enableReminder() {
        Task {
            let granted: Bool = await ReminderService.shared.requestAuthorization()
            AppSettings.reminderEnabled = granted
            await ReminderService.shared.refresh()
        }
    }
}

/// Schermata di istruzione di una sezione.
struct AssessmentSectionIntroView: View {
    let section: Int
    let onBegin: () -> Void

    private var info: AssessmentEngine.SectionInfo {
        AssessmentEngine.sections[min(max(section, 1), 4) - 1]
    }

    private var text: String {
        switch section {
        case 1: return "Leggerai ad alta voce alcune frasi e un breve brano, una frase alla volta. Puoi rileggere una frase una sola volta."
        case 2: return "Il tutor ti dà alcune consegne da svolgere parlando. Sullo schermo trovi una traccia con i punti di cui puoi parlare. Hai qualche secondo per pensare, poi parli per circa un minuto."
        case 3: return "Ascolterai cinque brani, dal più facile al più difficile, e risponderai a qualche domanda, toccando o a voce. Puoi riascoltare ogni brano una volta. Se non sai una risposta tocca «Non so»."
        default: return "Completerai o correggerai alcune frasi a voce. Se non sai una risposta tocca «Non so» e vai avanti."
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sezione \(section) di 4 · \(info.title)")
                        .appFont(.title2, weight: .bold)
                        .foregroundStyle(AppColor.fg)
                        .accessibilityAddTraits(.isHeader)
                    Text("Circa \(info.minutes) minuti").appFont(.callout).foregroundStyle(AppColor.fgMuted)
                    Text(text).appFont(.body).foregroundStyle(AppColor.fg)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            BigActionButton(title: "Inizio", systemImage: "play.fill", action: onBegin)
        }
        .padding(.horizontal, AppMetric.margin)
        .padding(.bottom, 12)
    }
}
