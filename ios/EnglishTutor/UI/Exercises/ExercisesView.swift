import SwiftData
import SwiftUI

struct ExercisesView: View {
    @Environment(AppRouter.self) private var router
    @Query(sort: \WeakPoint.score, order: .reverse) private var points: [WeakPoint]
    @Query(sort: \AssessmentResult.takenAt, order: .reverse) private var results: [AssessmentResult]

    private var activePoints: [WeakPoint] {
        Array(points.filter { $0.status == "active" }.prefix(3))
    }

    private var otherPoints: [WeakPoint] {
        points.filter { $0.status != "active" && !$0.occurrences.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Group {
                if activePoints.isEmpty && otherPoints.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            recommended
                            others
                        }
                        .padding(16)
                    }
                }
            }
            .screenBackground()
            .navigationTitle("Esercizi")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var hasCompletedTest: Bool {
        results.contains(where: { $0.isCompleted })
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nessun esercizio per ora", systemImage: "dumbbell.fill")
        } description: {
            Text("Dopo il test di livello o qualche sessione troviamo i punti su cui lavorare.")
        } actions: {
            if hasCompletedTest {
                Button("Parla ora") {
                    router.selectedTab = .talk
                    router.startConversation(topic: nil, useDefault: true)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Fai il test") { router.openAssessment() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private var recommended: some View {
        if !activePoints.isEmpty {
            SectionHeader(title: "Consigliati")
            ForEach(activePoints, id: \.key) { (point: WeakPoint) in
                recommendedCard(point)
            }
        }
    }

    private func recommendedCard(_ point: WeakPoint) -> some View {
        let proposal: ExerciseProposal? = WeakPointRegistry.shared.exercise(forKey: point.key)
        return VStack(alignment: .leading, spacing: 8) {
            Text(point.label).appFont(.headline).foregroundStyle(AppColor.fg).englishText()
            if let proposal {
                Text("\(proposal.minutes) minuti · \(proposal.exerciseTitleIt)")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
                Button("Inizia") { router.startExercise(proposal) }
                    .buttonStyle(.borderedProminent)
                    .tint(AppColor.accent)
            }
        }
        .cardStyle()
    }

    @ViewBuilder
    private var others: some View {
        if !otherPoints.isEmpty {
            SectionHeader(title: "Tutti i punti deboli")
            ForEach(otherPoints, id: \.key) { (point: WeakPoint) in
                otherRow(point)
            }
        }
    }

    private func otherRow(_ point: WeakPoint) -> some View {
        let proposal: ExerciseProposal? = WeakPointRegistry.shared.exercise(forKey: point.key)
        return VStack(alignment: .leading, spacing: 8) {
            WeakPointRow(point: point)
            if let proposal {
                Button("Esercitati (\(proposal.minutes) min)") { router.startExercise(proposal) }
                    .buttonStyle(.bordered)
                    .tint(AppColor.accent)
            }
        }
        .cardStyle()
    }
}
