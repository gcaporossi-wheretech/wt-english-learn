import SwiftUI

struct SessionDetailView: View {
    let session: TutorSession

    @State private var analysis = AnalysisService.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                pronunciationBlock
                summaryBlock
                transcript
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle(Fmt.day(session.startedAt))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(SessionLabels.title(session)).appFont(.headline).foregroundStyle(AppColor.fg)
            Text("\(Fmt.dayTime(session.startedAt)) · \(Fmt.duration(session.duration))")
                .appFont(.callout)
                .foregroundStyle(AppColor.fgMuted)
        }
    }

    @ViewBuilder
    private var pronunciationBlock: some View {
        if let scores = SessionStats.average(of: session) {
            PronunciationStrip(scores: scores)
                .cardStyle()
        }
    }

    @ViewBuilder
    private var summaryBlock: some View {
        if analysis.isRunning(session) {
            HStack(spacing: 12) {
                ProgressView()
                Text("Sto analizzando la sessione…").appFont(.callout)
            }
            .cardStyle()
        } else if session.analysisState == .done {
            NavigationLink {
                SessionSummaryView(session: session)
            } label: {
                Label("Vedi riepilogo", systemImage: "doc.text.magnifyingglass")
                    .appFont(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .cardStyle()
            }
            .buttonStyle(.plain)
        } else if session.analysisState == .tooShort {
            Text("Sessione troppo breve per un riepilogo.")
                .appFont(.callout)
                .foregroundStyle(AppColor.fgMuted)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Riepilogo non ancora generato").appFont(.headline).foregroundStyle(AppColor.fg)
                if let err = analysis.errors[session.id] {
                    Text(err).appFont(.callout).foregroundStyle(AppColor.warn)
                }
                Button("Genera adesso") {
                    Task { await analysis.analyze(session) }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppColor.accent)
            }
            .cardStyle()
        }
    }

    private var corrections: [Int: [SessionReview.Correction]] {
        guard session.analysisState == .done, let review = session.review else { return [:] }
        return Dictionary(grouping: review.corrections, by: { (c: SessionReview.Correction) -> Int in c.turnIndex })
    }

    private var transcript: some View {
        let byTurn: [Int: [SessionReview.Correction]] = corrections
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Trascritto")
            ForEach(session.orderedTurns, id: \.index) { (turn: Turn) in
                VStack(alignment: .trailing, spacing: 8) {
                    TurnBubble(turn: turn, showPronunciation: true)
                    if turn.role == "user", let list = byTurn[turn.index], !list.isEmpty {
                        correctionsGroup(list)
                    }
                }
            }
        }
    }

    private func correctionsGroup(_ list: [SessionReview.Correction]) -> some View {
        DisclosureGroup {
            VStack(spacing: 8) {
                ForEach(list) { (c: SessionReview.Correction) in
                    CorrectionCard(correction: c)
                }
            }
            .padding(.top, 8)
        } label: {
            Label(list.count == 1 ? "1 correzione" : "\(list.count) correzioni", systemImage: "pencil.and.outline")
                .appFont(.callout)
                .foregroundStyle(AppColor.warn)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
