import SwiftData
import SwiftUI

private struct MonthGroup: Identifiable {
    let id: Date
    let sessions: [TutorSession]
}

struct SessionsListView: View {
    @Environment(AppRouter.self) private var router
    @Query(sort: \TutorSession.startedAt, order: .reverse) private var sessions: [TutorSession]
    @State private var pendingDelete: TutorSession?
    @State private var network = NetworkMonitor.shared

    private var closedSessions: [TutorSession] {
        sessions.filter { $0.endedAt != nil }
    }

    private var groups: [MonthGroup] {
        let calendar = Calendar.current
        var buckets: [Date: [TutorSession]] = [:]
        for s in closedSessions {
            let comps = calendar.dateComponents([.year, .month], from: s.startedAt)
            let key: Date = calendar.date(from: comps) ?? s.startedAt
            buckets[key, default: []].append(s)
        }
        let keys: [Date] = buckets.keys.sorted(by: >)
        return keys.map { (key: Date) -> MonthGroup in MonthGroup(id: key, sessions: buckets[key] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if closedSessions.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .screenBackground()
            .navigationTitle("Sessioni")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(
                "Eliminare la sessione?",
                isPresented: deleteBinding,
                titleVisibility: .visible
            ) {
                Button("Elimina", role: .destructive) {
                    if let s = pendingDelete { WeakPointRegistry.shared.deleteSession(s) }
                    pendingDelete = nil
                }
                Button("Annulla", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("Il trascritto e il riepilogo non si recuperano.")
            }
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding<Bool>(
            get: { pendingDelete != nil },
            set: { (shown: Bool) in if !shown { pendingDelete = nil } }
        )
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nessuna sessione ancora.", systemImage: "clock.arrow.circlepath")
        } description: {
            Text("Qui trovi il trascritto e le correzioni di ogni conversazione.")
        } actions: {
            Button("Parla ora") {
                router.selectedTab = .talk
                router.startConversation(topic: nil, useDefault: true)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var list: some View {
        List {
            if !network.isOnline {
                Section {
                    Label("Sei offline: vedi solo i dati salvati.", systemImage: "wifi.exclamationmark")
                        .appFont(.callout)
                }
            }
            ForEach(groups) { (group: MonthGroup) in
                Section(Fmt.month(group.id)) {
                    ForEach(group.sessions) { (s: TutorSession) in
                        NavigationLink {
                            SessionDetailView(session: s)
                        } label: {
                            SessionRow(session: s)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = s
                            } label: {
                                Label("Elimina", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }
}

struct SessionRow: View {
    let session: TutorSession

    var body: some View {
        let scores: PronScores? = SessionStats.average(of: session)
        VStack(alignment: .leading, spacing: 6) {
            Text(Fmt.dayTime(session.startedAt)).appFont(.headline)
            Text(SessionLabels.title(session)).appFont(.callout).foregroundStyle(AppColor.fgMuted).lineLimit(3)
            AdaptiveStack(spacing: 8) {
                Text(Fmt.duration(session.duration)).appFont(.footnote).foregroundStyle(AppColor.fgMuted)
                if let scores { ScoreChip(label: "Pronuncia", value: scores.overall) }
                statusText
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusText: some View {
        switch session.analysisState {
        case .done:
            if let review = session.review {
                let n: Int = review.corrections.count
                Text(n == 1 ? "1 correzione" : "\(n) correzioni").appFont(.footnote).foregroundStyle(AppColor.fgMuted)
            }
        case .pending:
            Text("Analisi in attesa").appFont(.footnote).foregroundStyle(AppColor.fgMuted)
        case .failed:
            Text("Analisi non riuscita").appFont(.footnote).foregroundStyle(AppColor.warn)
        case .none, .tooShort:
            EmptyView()
        }
    }
}

enum SessionLabels {
    static func mode(_ session: TutorSession) -> String {
        switch session.mode {
        case "news": return "Attualità"
        case "exercise": return "Esercizio"
        default: return "Chiacchierata libera"
        }
    }

    static func title(_ session: TutorSession) -> String {
        if let t = session.topicTitle, !t.isEmpty { return "\(mode(session)): \(t)" }
        return mode(session)
    }
}
