import SwiftData
import SwiftUI

struct ParlaView: View {
    @Environment(AppRouter.self) private var router
    @Query(sort: \TutorSession.startedAt, order: .reverse) private var sessions: [TutorSession]
    @Query(sort: \AssessmentResult.takenAt, order: .reverse) private var results: [AssessmentResult]
    @Query(sort: \WeakPoint.score, order: .reverse) private var points: [WeakPoint]

    @State private var showSettings = false
    @State private var showTopics = UITestOptions.openTopicPicker
    @State private var pendingTopic: ProxyClient.Topic?
    @State private var hasPendingStart = false
    @State private var snoozeTick = 0
    @State private var network = NetworkMonitor.shared

    private enum ReminderState {
        case none
        case resume(section: Int, stale: Bool)
        case neverTaken
        case due(weeks: Int)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    banners
                    reminderCard
                    actionButtons
                    exerciseCard
                    lastSessionRow
                }
                .padding(AppMetric.margin)
            }
            .screenBackground()
            .navigationTitle("Parla")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Impostazioni")
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showTopics, onDismiss: startPendingTopic) {
                TopicPickerView { (topic: ProxyClient.Topic?) in
                    pendingTopic = topic
                    hasPendingStart = true
                }
            }
        }
    }

    private func startPendingTopic() {
        guard hasPendingStart else { return }
        let topic = pendingTopic
        pendingTopic = nil
        hasPendingStart = false
        router.startConversation(topic: topic)
    }

    // MARK: Parti

    @ViewBuilder
    private var banners: some View {
        if ProxyClient.current == nil {
            StateBanner(message: "Manca il token di accesso.", systemImage: "key.fill",
                        actionTitle: "Apri impostazioni") { showSettings = true }
        }
        if !network.isOnline {
            StateBanner(message: "Sei offline: vedi solo i dati salvati.", systemImage: "wifi.exclamationmark")
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 8) {
            BigActionButton(title: "Chiacchierata libera", systemImage: "text.bubble.fill") {
                router.startConversation(topic: nil, useDefault: true)
            }
            BigActionButton(title: "Scegli un argomento", systemImage: "newspaper.fill", kind: .secondary) {
                showTopics = true
            }
        }
    }

    /// C'è almeno un test completato con una versione di rubrica precedente.
    private var hasOutdatedTest: Bool {
        results.contains(where: { $0.isCompleted && !AssessmentAnalytics.isCurrent($0) })
    }

    private func reminderState() -> ReminderState {
        _ = snoozeTick
        if let running = results.first(where: { $0.status == "inProgress" }) {
            return .resume(section: min(max(running.nextSection, 1), 4), stale: running.isStale())
        }
        // I test fatti con una versione di rubrica precedente non valgono come baseline: si ripropone il test iniziale.
        let completed: [AssessmentResult] = results.filter { $0.isCompleted && AssessmentAnalytics.isCurrent($0) }
        if completed.isEmpty { return .neverTaken }
        if let snooze = AppSettings.reminderSnoozedUntil, snooze > Date() { return .none }
        if let days = ReminderService.shared.daysUntilNextTest(), days <= 0 {
            return .due(weeks: AppSettings.reminderWeeks)
        }
        return .none
    }

    @ViewBuilder
    private var reminderCard: some View {
        switch reminderState() {
        case .none:
            EmptyView()
        case .resume(let section, let stale):
            reminderBox(
                title: "Test in corso: sezione \(section) di 4",
                text: stale ? "È fermo da più di 7 giorni: conviene ricominciare." : "Puoi riprendere da dove sei rimasto.",
                primary: stale ? "Ricomincia" : "Riprendi",
                showLater: false
            ) { router.openAssessment(restart: stale) }
        case .neverTaken:
            reminderBox(
                title: hasOutdatedTest ? "Rifai il test di livello" : "Non hai ancora fatto il test di livello",
                text: hasOutdatedTest
                    ? "Il test è stato reso più facile da seguire: il risultato precedente non è confrontabile, ma resta salvato."
                    : "Serve a tarare il tutor sul tuo livello.",
                primary: "Inizia il test",
                showLater: false
            ) { router.openAssessment() }
        case .due(let weeks):
            reminderBox(
                title: "È ora del test di livello",
                text: "Sono passate \(weeks) settimane dall'ultimo test.",
                primary: "Inizia",
                showLater: true
            ) { router.openAssessment() }
        }
    }

    private func reminderBox(title: String, text: String, primary: String, showLater: Bool,
                             action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "bell.badge.fill")
                .appFont(.headline)
                .foregroundStyle(AppColor.fg)
            Text(text).appFont(.callout).foregroundStyle(AppColor.fgMuted)
            HStack(spacing: 12) {
                Button(primary, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(AppColor.accent)
                if showLater {
                    Button("Più tardi") {
                        ReminderService.shared.snooze(days: 3)
                        snoozeTick += 1
                        Task { await ReminderService.shared.refresh() }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .cardStyle()
    }

    @ViewBuilder
    private var exerciseCard: some View {
        if points.contains(where: { $0.status == "active" }),
           let proposal = WeakPointRegistry.shared.recommendedExercise() {
            VStack(alignment: .leading, spacing: 6) {
                Text("Esercizio consigliato").appFont(.headline).foregroundStyle(AppColor.fg)
                Text("\(proposal.categoryTitleIt), \(proposal.minutes) minuti")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
                Button("Prova") { router.startExercise(proposal) }
                    .buttonStyle(.borderedProminent)
                    .tint(AppColor.accent)
            }
            .cardStyle()
        }
    }

    @ViewBuilder
    private var lastSessionRow: some View {
        if let last = sessions.first(where: { $0.endedAt != nil }) {
            NavigationLink {
                SessionDetailView(session: last)
            } label: {
                HStack {
                    Text("Ultima sessione: \(Fmt.day(last.startedAt)), \(Fmt.duration(last.duration))")
                        .appFont(.callout)
                        .foregroundStyle(AppColor.fg)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(AppColor.fgMuted).accessibilityHidden(true)
                }
                .cardStyle()
            }
            .buttonStyle(.plain)
        }
    }
}
