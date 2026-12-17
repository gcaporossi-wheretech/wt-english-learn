import Charts
import SwiftData
import SwiftUI

/// Registro degli errori ricorrenti e punti su cui insiste il tutor.
struct WeakPointsView: View {
    var allowsPractice: Bool = true

    @Query(sort: \WeakPoint.score, order: .reverse) private var points: [WeakPoint]
    @State private var filter: Filter = .active

    enum Filter: String, CaseIterable, Identifiable {
        case active, all, resolved
        var id: String { rawValue }
        var title: String {
            switch self {
            case .active: return "Attivi"
            case .all: return "Tutti"
            case .resolved: return "Risolti"
            }
        }
    }

    private var activePoints: [WeakPoint] {
        Array(points.filter { $0.status == "active" }.prefix(3))
    }

    private var registry: [WeakPoint] {
        let base: [WeakPoint]
        switch filter {
        case .active: base = points.filter { $0.status == "active" }
        case .all: base = points.filter { !$0.occurrences.isEmpty }
        case .resolved: base = points.filter { $0.status == "resolved" }
        }
        return base.sorted { (a: WeakPoint, b: WeakPoint) -> Bool in
            WeakPointStats.recent(a) > WeakPointStats.recent(b)
        }
    }

    var body: some View {
        Group {
            if points.isEmpty {
                ContentUnavailableView(
                    "Nessun errore ricorrente registrato",
                    systemImage: "checkmark.seal",
                    description: Text("Dopo qualche sessione con riepilogo vedrai qui i punti su cui lavorare.")
                )
            } else {
                list
            }
        }
        .screenBackground()
        .navigationTitle("Punti deboli")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var list: some View {
        List {
            Section {
                Text("Il tutor presta più attenzione a questi punti nelle correzioni e nei primi minuti di conversazione.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
            } header: {
                Text("Su cosa insiste il tutor")
            }
            Section {
                if activePoints.isEmpty {
                    Text("Nessun punto attivo per ora.").foregroundStyle(AppColor.fgMuted)
                }
                ForEach(activePoints, id: \.key) { (p: WeakPoint) in
                    row(p)
                }
            }
            Section {
                Picker("Filtro", selection: $filter) {
                    ForEach(Filter.allCases) { (f: Filter) in
                        Text(f.title).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                if registry.isEmpty {
                    Text("Nessuna voce in questo elenco.").foregroundStyle(AppColor.fgMuted)
                }
                ForEach(registry, id: \.key) { (p: WeakPoint) in
                    row(p)
                }
            } header: {
                Text("Registro")
            }
        }
    }

    private func row(_ p: WeakPoint) -> some View {
        NavigationLink {
            WeakPointDetailView(point: p, allowsPractice: allowsPractice)
        } label: {
            WeakPointRow(point: p)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if p.status == "active" {
                Button("Non più attivo") {
                    WeakPointRegistry.shared.setOverride(key: p.key, to: "inactive")
                }
                .tint(AppColor.warn)
            } else {
                Button("Segna come attivo") {
                    WeakPointRegistry.shared.setOverride(key: p.key, to: "active")
                }
                .tint(AppColor.accent)
            }
        }
    }
}

struct WeakPointDetailView: View {
    let point: WeakPoint
    var allowsPractice: Bool = true

    @Environment(AppRouter.self) private var router
    @Query private var sessions: [TutorSession]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                weeklyChart
                examples
                if allowsPractice { practiceButton }
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("Dettaglio")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Segna come attivo") { WeakPointRegistry.shared.setOverride(key: point.key, to: "active") }
                    Button("Segna come non più attivo") { WeakPointRegistry.shared.setOverride(key: point.key, to: "inactive") }
                    if point.userOverride != nil {
                        Button("Rimuovi la scelta") { WeakPointRegistry.shared.setOverride(key: point.key, to: nil) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Altre azioni")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(point.label).appFont(.title2, weight: .bold).foregroundStyle(AppColor.fg).englishText()
            AdaptiveStack(spacing: 8) {
                CategoryTag(categoryId: point.category)
                Text(WeakPointStats.statusLabel(point.status))
                    .appFont(.footnote)
                    .foregroundStyle(AppColor.fgMuted)
            }
            if let text = Taxonomy.shared.category(point.category)?.description, !text.isEmpty {
                Text(text).appFont(.callout).foregroundStyle(AppColor.fgMuted)
            }
        }
    }

    private var weeklyChart: some View {
        let buckets: [WeakPointStats.WeekBucket] = WeakPointStats.weeks(point)
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Occorrenze per settimana")
            Chart(buckets) { (b: WeakPointStats.WeekBucket) in
                BarMark(x: .value("Settimane fa", b.label), y: .value("Errori", b.count))
                    .foregroundStyle(AppColor.warn)
            }
            .chartXAxisLabel("settimane fa")
            .frame(height: 140)
            .accessibilityLabel("Occorrenze per settimana, ultime 8 settimane")
            .accessibilityValue(buckets.map { (b: WeakPointStats.WeekBucket) -> String in
                "\(b.id) settimane fa: \(b.count)"
            }.joined(separator: ". "))
        }
        .cardStyle()
    }

    private var exampleList: [ErrorOccurrence] {
        let withText: [ErrorOccurrence] = point.occurrences.filter { !$0.original.isEmpty || !$0.corrected.isEmpty }
        let sorted: [ErrorOccurrence] = withText.sorted { (a: ErrorOccurrence, b: ErrorOccurrence) -> Bool in a.date > b.date }
        return Array(sorted.prefix(5))
    }

    /// Sessione da cui viene l'esempio; nil per i test o se la sessione non esiste più.
    private func sessionFor(_ o: ErrorOccurrence) -> TutorSession? {
        if o.source == "assessment" { return nil }
        return sessions.first(where: { (s: TutorSession) -> Bool in s.id == o.sessionId })
    }

    @ViewBuilder
    private var examples: some View {
        let list: [ErrorOccurrence] = exampleList
        if !list.isEmpty {
            SectionHeader(title: "Ultimi esempi")
            ForEach(list, id: \.id) { (o: ErrorOccurrence) in
                VStack(alignment: .leading, spacing: 4) {
                    CorrectionCard(occurrence: o, categoryId: point.category)
                    if let linked = sessionFor(o) {
                        NavigationLink {
                            SessionDetailView(session: linked)
                        } label: {
                            Label("Vai alla sessione del \(Fmt.day(linked.startedAt))", systemImage: "clock.arrow.circlepath")
                                .appFont(.footnote)
                                .frame(minHeight: 44, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var practiceButton: some View {
        if let proposal = WeakPointRegistry.shared.exercise(forKey: point.key) {
            BigActionButton(title: "Esercitati (\(proposal.minutes) min)", systemImage: "dumbbell.fill") {
                router.startExercise(proposal)
            }
        }
    }
}
