import SwiftData
import SwiftUI

struct ProgressTabView: View {
    @Environment(AppRouter.self) private var router
    @Query(sort: \AssessmentResult.takenAt, order: .reverse) private var results: [AssessmentResult]
    @Query(sort: \WeakPoint.score, order: .reverse) private var points: [WeakPoint]

    @State private var showSettings = false
    @State private var network = NetworkMonitor.shared

    /// Test completati, dal più recente.
    private var completed: [AssessmentResult] {
        results.filter { $0.isCompleted }
    }

    /// Data del prossimo test consigliato: ultimo test completato più l'intervallo del promemoria.
    private var nextTestDate: Date? {
        guard let last = completed.first else { return nil }
        return last.takenAt.addingTimeInterval(Double(AppSettings.reminderWeeks) * 7 * 86400)
    }

    private var activePoints: [WeakPoint] {
        Array(points.filter { $0.status == "active" }.prefix(3))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !network.isOnline {
                        StateBanner(message: "Sei offline: vedi solo i dati salvati.", systemImage: "wifi.exclamationmark")
                    }
                    levelCard
                    nextTestCard
                    chartSection
                    weakPointsSection
                    previousTests
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle("Progressi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Impostazioni")
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    // MARK: Livello

    @ViewBuilder
    private var levelCard: some View {
        if let latest = completed.first {
            NavigationLink {
                AssessmentProfileView(result: latest, isFresh: false, onPrimary: nil)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Livello attuale").appFont(.headline).foregroundStyle(AppColor.fg)
                    HStack(spacing: 12) {
                        CEFRBadge(level: latest.profile?.overall.level)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Test del \(Fmt.day(latest.takenAt))").appFont(.callout).foregroundStyle(AppColor.fgMuted)
                            if completed.count > 1, let start = completed.last?.profile?.overall.level {
                                Text("Partenza: \(start)").appFont(.callout).foregroundStyle(AppColor.fgMuted)
                            }
                        }
                    }
                }
                .cardStyle()
            }
            .buttonStyle(.plain)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Non hai ancora un livello misurato").appFont(.headline).foregroundStyle(AppColor.fg)
                Text("Fai il test di livello (25 minuti)").appFont(.callout).foregroundStyle(AppColor.fgMuted)
                Button("Inizia") { router.openAssessment() }
                    .buttonStyle(.borderedProminent)
                    .tint(AppColor.accent)
            }
            .cardStyle()
        }
    }

    @ViewBuilder
    private var nextTestCard: some View {
        if let running = results.first(where: { $0.status == "inProgress" }) {
            let section: Int = min(max(running.nextSection, 1), 4)
            let stale: Bool = running.isStale()
            VStack(alignment: .leading, spacing: 8) {
                Label("Test in corso: sezione \(section) di 4", systemImage: "checklist")
                    .appFont(.headline)
                    .foregroundStyle(AppColor.fg)
                Button(stale ? "Ricomincia" : "Riprendi") { router.openAssessment(restart: stale) }
                    .buttonStyle(.borderedProminent)
                    .tint(AppColor.accent)
            }
            .cardStyle()
        } else if !completed.isEmpty, let days = ReminderService.shared.daysUntilNextTest() {
            VStack(alignment: .leading, spacing: 8) {
                if days > 0 {
                    Label(days == 1 ? "Prossimo test consigliato tra 1 giorno" : "Prossimo test consigliato tra \(days) giorni",
                          systemImage: "bell.badge.fill")
                        .appFont(.callout)
                        .foregroundStyle(AppColor.fg)
                    if let due = nextTestDate {
                        Text("Data consigliata: \(Fmt.day(due))")
                            .appFont(.footnote)
                            .foregroundStyle(AppColor.fgMuted)
                    }
                    Button("Fai il test adesso") { router.openAssessment() }
                        .buttonStyle(.bordered)
                        .tint(AppColor.accent)
                } else {
                    Label("È ora di rifare il test", systemImage: "bell.badge.fill")
                        .appFont(.headline)
                        .foregroundStyle(AppColor.fg)
                    Button("Inizia") { router.openAssessment() }
                        .buttonStyle(.borderedProminent)
                        .tint(AppColor.accent)
                }
            }
            .cardStyle()
        }
    }

    // MARK: Grafico, punti deboli, test precedenti

    @ViewBuilder
    private var chartSection: some View {
        if !completed.isEmpty {
            ProgressChartView(results: Array(completed.reversed()))
        }
    }

    @ViewBuilder
    private var weakPointsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Punti deboli attivi")
            if activePoints.isEmpty {
                Text("Nessun punto debole attivo per ora.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
            }
            ForEach(activePoints, id: \.key) { (p: WeakPoint) in
                NavigationLink {
                    WeakPointDetailView(point: p)
                } label: {
                    WeakPointRow(point: p).cardStyle()
                }
                .buttonStyle(.plain)
            }
            NavigationLink {
                WeakPointsView()
            } label: {
                Label("Vedi il registro", systemImage: "list.bullet")
                    .appFont(.callout)
                    .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder
    private var previousTests: some View {
        if !completed.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Test precedenti")
                ForEach(completed, id: \.id) { (r: AssessmentResult) in
                    NavigationLink {
                        AssessmentProfileView(result: r, isFresh: false, onPrimary: nil)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Fmt.day(r.takenAt)).appFont(.headline).foregroundStyle(AppColor.fg)
                                Text(r.kind == "baseline" ? "Iniziale" : "Periodico")
                                    .appFont(.footnote)
                                    .foregroundStyle(AppColor.fgMuted)
                            }
                            Spacer()
                            CEFRBadge(level: r.profile?.overall.level, large: false)
                        }
                        .cardStyle()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
