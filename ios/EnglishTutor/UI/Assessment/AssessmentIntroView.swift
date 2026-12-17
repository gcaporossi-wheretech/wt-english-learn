import SwiftData
import SwiftUI

/// Introduzione al test di livello: sezioni, durata, avvio o ripresa.
struct AssessmentIntroView: View {
    /// `restart` vero: scarta il test in corso e ricomincia.
    let onStart: (Bool) -> Void

    @Query(sort: \AssessmentResult.startedAt, order: .reverse) private var results: [AssessmentResult]

    private var inProgress: AssessmentResult? {
        results.first(where: { $0.status == "inProgress" })
    }

    private var hasCompletedTest: Bool {
        results.contains(where: { $0.isCompleted })
    }

    private static let icons: [String] = ["book.fill", "bubble.left.fill", "ear.fill", "square.and.pencil"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Test di livello")
                    .appFont(.largeTitle, weight: .bold)
                    .foregroundStyle(AppColor.fg)
                    .accessibilityAddTraits(.isHeader)
                Text("Quattro sezioni, circa 25 minuti in tutto. Puoi fermarti e riprendere da dove sei rimasto. Durante il test il tutor non corregge: il feedback arriva alla fine.")
                    .appFont(.body)
                    .foregroundStyle(AppColor.fg)
                Text("Non è un esame: parti dalle cose facili e il test sale piano piano. Se una domanda è troppo difficile tocca «Non so» e vai avanti. Nell'ascolto puoi riascoltare ogni brano una volta.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fg)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(AssessmentEngine.sections) { (s: AssessmentEngine.SectionInfo) in
                        sectionRow(s)
                    }
                }
                .cardStyle()
                Label("Cerca un posto silenzioso e usa le cuffie se puoi.", systemImage: "headphones")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
                buttons
                if !hasCompletedTest {
                    Text("Il test iniziale va fatto due volte a pochi giorni di distanza per tarare la misura.")
                        .appFont(.footnote)
                        .foregroundStyle(AppColor.fgMuted)
                }
            }
            .padding(16)
        }
    }

    private func sectionRow(_ s: AssessmentEngine.SectionInfo) -> some View {
        let icon: String = s.number >= 1 && s.number <= Self.icons.count ? Self.icons[s.number - 1] : "checklist"
        return Label {
            Text("\(s.number) \(s.title), \(s.minutes) min")
                .appFont(.body)
                .foregroundStyle(AppColor.fg)
        } icon: {
            Image(systemName: icon).foregroundStyle(AppColor.accent)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if let running = inProgress {
            let section: Int = min(max(running.nextSection, 1), 4)
            if running.isStale() {
                Text("Il test in corso è fermo da più di 7 giorni: conviene ricominciare.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
                BigActionButton(title: "Ricomincia", systemImage: "arrow.counterclockwise") { onStart(true) }
            } else {
                BigActionButton(title: "Riprendi dalla sezione \(section)", systemImage: "play.fill") { onStart(false) }
                BigActionButton(title: "Ricomincia da capo", systemImage: "arrow.counterclockwise", kind: .secondary) { onStart(true) }
            }
        } else {
            BigActionButton(title: "Inizia", systemImage: "play.fill") { onStart(false) }
        }
    }
}
