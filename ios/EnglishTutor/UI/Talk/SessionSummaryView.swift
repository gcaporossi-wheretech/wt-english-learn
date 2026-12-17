import Charts
import SwiftData
import SwiftUI

/// Riepilogo scritto di fine sessione (analisi di Opus). Cover a fine conversazione o push dal dettaglio.
struct SessionSummaryView: View {
    let session: TutorSession
    var asCover: Bool = false

    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.hapticsEnabled) private var haptics = true
    @State private var analysis = AnalysisService.shared

    var body: some View {
        content
            .screenBackground()
            .navigationTitle("Riepilogo")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(trigger: session.analysisStatus) { (_: String, new: String) -> SensoryFeedback? in
                (new == "done" && haptics) ? SensoryFeedback.success : nil
            }
    }

    private func close() {
        if asCover { router.closeCover() } else { dismiss() }
    }

    @ViewBuilder
    private var content: some View {
        if analysis.isRunning(session) {
            progressView
        } else if session.analysisState == .done, let review = session.review {
            SummaryContent(session: session, review: review, asCover: asCover, onClose: { close() })
        } else if session.analysisState == .tooShort {
            messageView(text: "Sessione troppo breve per un riepilogo.", retry: false)
        } else if session.analysisState == .failed || session.analysisState == .done || analysis.errors[session.id] != nil {
            messageView(text: analysis.errors[session.id] ?? "Non sono riuscito ad analizzare la sessione.", retry: true)
        } else {
            progressView
        }
    }

    private var progressView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView()
            Text("Sto analizzando la sessione… di solito 10-20 secondi")
                .appFont(.callout)
                .foregroundStyle(AppColor.fgMuted)
                .multilineTextAlignment(.center)
            BigActionButton(title: "Chiudi, lo guarderò dopo", systemImage: "xmark", kind: .secondary) { close() }
            Spacer()
        }
        .padding(16)
    }

    private func messageView(text: String, retry: Bool) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: retry ? "exclamationmark.triangle.fill" : "clock")
                .appFont(.largeTitle)
                .foregroundStyle(retry ? AppColor.bad : AppColor.fgMuted)
                .accessibilityHidden(true)
            Text(text)
                .appFont(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(AppColor.fg)
            if retry {
                Text("Il trascritto resta salvato.").appFont(.callout).foregroundStyle(AppColor.fgMuted)
                BigActionButton(title: "Riprova", systemImage: "arrow.clockwise") {
                    Task { await analysis.analyze(session) }
                }
            }
            BigActionButton(title: "Chiudi", systemImage: "xmark", kind: .secondary) { close() }
            Spacer()
        }
        .padding(16)
    }
}

private struct TurnPoint: Identifiable {
    let id: Int
    let value: Int
}

private struct SummaryContent: View {
    let session: TutorSession
    let review: SessionReview
    let asCover: Bool
    let onClose: () -> Void

    @Environment(AppRouter.self) private var router
    @Query(sort: \TutorSession.startedAt, order: .reverse) private var allSessions: [TutorSession]
    @State private var showAll = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                pronunciationSection
                correctionsSection
                strengthsSection
                reviewSection
                expressionsSection
                buttons
            }
            .padding(16)
        }
    }

    // MARK: Intestazione

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if asCover {
                Text("Riepilogo").appFont(.largeTitle, weight: .bold).foregroundStyle(AppColor.fg)
                    .accessibilityAddTraits(.isHeader)
            }
            let topic: String = session.topicTitle ?? "Chiacchierata libera"
            Text("\(Fmt.dayTime(session.startedAt)) · \(Fmt.duration(session.duration)) · \(topic)")
                .appFont(.callout)
                .foregroundStyle(AppColor.fgMuted)
            if !review.summary.overallComment.isEmpty {
                Text(review.summary.overallComment)
                    .appFont(.body)
                    .foregroundStyle(AppColor.fg)
                    .padding(.top, 4)
            }
        }
    }

    // MARK: Pronuncia

    private var turnPoints: [TurnPoint] {
        var out: [TurnPoint] = []
        var n = 0
        for t in session.orderedTurns where t.role == "user" {
            n += 1
            if let p = t.pronunciation { out.append(TurnPoint(id: n, value: p.overall)) }
        }
        return out
    }

    private func previousAverage() -> (value: Int, count: Int)? {
        let before: [TutorSession] = allSessions.filter { $0.endedAt != nil && $0.startedAt < session.startedAt }
        var values: [Int] = []
        for s in before.prefix(5) {
            if let avg = SessionStats.average(of: s) { values.append(avg.overall) }
        }
        guard !values.isEmpty else { return nil }
        let sum: Int = values.reduce(0, +)
        return (Int((Double(sum) / Double(values.count)).rounded()), values.count)
    }

    @ViewBuilder
    private var pronunciationSection: some View {
        if let scores = SessionStats.average(of: session) {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Pronuncia")
                HStack(alignment: .center, spacing: 16) {
                    ScoreRing(value: scores.overall, label: "Complessiva")
                    VStack(alignment: .leading, spacing: 8) {
                        ScoreChip(label: "Accuratezza", value: scores.accuracy)
                        ScoreChip(label: "Fluenza", value: scores.fluency)
                        if let p = scores.prosody { ScoreChip(label: "Prosodia", value: p) }
                    }
                }
                comparisonRow(scores)
                sparkline
            }
            .cardStyle()
        }
    }

    @ViewBuilder
    private func comparisonRow(_ scores: PronScores) -> some View {
        if let prev = previousAverage() {
            let diff: Int = scores.overall - prev.value
            let change: AssessmentAnalytics.Change = abs(diff) < 2 ? .stable : (diff > 0 ? .up(Double(diff)) : .down(Double(diff)))
            HStack(spacing: 8) {
                Text("Rispetto alle ultime \(prev.count) sessioni:")
                    .appFont(.footnote)
                    .foregroundStyle(AppColor.fgMuted)
                DeltaLabel(change: change, isLevel: false)
            }
        }
    }

    @ViewBuilder
    private var sparkline: some View {
        let points: [TurnPoint] = turnPoints
        if points.count >= 2 {
            Chart(points) { (p: TurnPoint) in
                LineMark(x: .value("Turno", p.id), y: .value("Pronuncia", p.value))
                    .foregroundStyle(AppColor.accent)
                PointMark(x: .value("Turno", p.id), y: .value("Pronuncia", p.value))
                    .foregroundStyle(AppColor.accent)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 60)
            .accessibilityLabel("Andamento della pronuncia per turno")
        }
    }

    // MARK: Correzioni

    private var sortedCorrections: [SessionReview.Correction] {
        review.corrections.sorted { (a: SessionReview.Correction, b: SessionReview.Correction) -> Bool in
            Self.rank(a.severity) < Self.rank(b.severity)
        }
    }

    private static func rank(_ severity: String) -> Int {
        if severity == "high" { return 0 }
        if severity == "medium" { return 1 }
        return 2
    }

    @ViewBuilder
    private var correctionsSection: some View {
        let all: [SessionReview.Correction] = sortedCorrections
        if !all.isEmpty {
            let shown: [SessionReview.Correction] = showAll ? all : Array(all.prefix(5))
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Da correggere")
                ForEach(shown) { (c: SessionReview.Correction) in
                    CorrectionCard(correction: c)
                }
                if all.count > 5 && !showAll {
                    Button("Mostra tutte (\(all.count))") { showAll = true }
                        .frame(minHeight: 44)
                }
            }
        }
    }

    // MARK: Punti di forza e ripasso

    @ViewBuilder
    private var strengthsSection: some View {
        let items: [String] = review.summary.strengths
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Punti di forza")
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    Label {
                        Text(pair.element).appFont(.body).foregroundStyle(AppColor.fg)
                    } icon: {
                        Image(systemName: "star.fill").foregroundStyle(AppColor.good)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var reviewSection: some View {
        let items: [SessionReview.ReviewPriority] = review.summary.reviewPriorities
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Da ripassare")
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    reviewRow(pair.element)
                }
            }
        }
    }

    private func reviewRow(_ item: SessionReview.ReviewPriority) -> some View {
        let proposal: ExerciseProposal? = WeakPointRegistry.shared.exercise(forKey: "\(item.category)/\(item.pattern)")
        return VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(item.advice).appFont(.body).foregroundStyle(AppColor.fg)
            } icon: {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(AppColor.accent)
            }
            if let proposal {
                Button("Esercitati") { router.startExercise(proposal) }
                    .buttonStyle(.bordered)
                    .tint(AppColor.accent)
            }
        }
        .cardStyle()
    }

    @ViewBuilder
    private var expressionsSection: some View {
        let items: [SessionReview.ExpressionToLearn] = review.summary.expressionsToLearn
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Espressioni da imparare")
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pair.element.expression).appFont(.body, weight: .bold).foregroundStyle(AppColor.fg).englishText()
                        Text(pair.element.meaning).appFont(.callout).foregroundStyle(AppColor.fgMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: Pulsanti

    private var buttons: some View {
        VStack(spacing: 12) {
            if let proposal = WeakPointRegistry.shared.recommendedExercise() {
                BigActionButton(title: "Fai l'esercizio consigliato (\(proposal.minutes) min)", systemImage: "dumbbell.fill") {
                    router.startExercise(proposal)
                }
            }
            BigActionButton(title: "Chiudi", systemImage: "xmark", kind: .secondary, action: onClose)
        }
        .padding(.top, 8)
    }
}
