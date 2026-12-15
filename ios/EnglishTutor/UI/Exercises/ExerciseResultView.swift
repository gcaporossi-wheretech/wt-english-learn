import SwiftUI

/// Esito dell'esercizio: arriva con l'analisi della sessione.
struct ExerciseResultView: View {
    let session: TutorSession
    let proposal: ExerciseProposal?
    let onRepeat: (() -> Void)?
    let onDone: () -> Void

    @State private var analysis = AnalysisService.shared
    @AppStorage(SettingsKey.hapticsEnabled) private var haptics = true

    var body: some View {
        content
            .padding(16)
            .screenBackground()
            .sensoryFeedback(trigger: session.analysisStatus) { (_: String, new: String) -> SensoryFeedback? in
                (new == "done" && haptics) ? SensoryFeedback.success : nil
            }
    }

    @ViewBuilder
    private var content: some View {
        if analysis.isRunning(session) {
            centered {
                ProgressView()
                Text("Calcolo l'esito…").font(.callout).foregroundStyle(AppColor.fgMuted)
            }
        } else if session.analysisState == .done, let review = session.review {
            resultView(review.exerciseResult)
        } else if session.analysisState == .tooShort {
            centered {
                Text("Esercizio troppo breve per calcolare l'esito.")
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
        } else if session.analysisState == .failed || analysis.errors[session.id] != nil {
            centered {
                Text(analysis.errors[session.id] ?? "Non sono riuscito a calcolare l'esito.")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                BigActionButton(title: "Riprova", systemImage: "arrow.clockwise") {
                    Task { await analysis.analyze(session) }
                }
            }
        } else {
            centered {
                ProgressView()
                Text("Calcolo l'esito…").font(.callout).foregroundStyle(AppColor.fgMuted)
            }
        }
    }

    private func centered<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        VStack(spacing: 16) {
            Spacer()
            inner()
            BigActionButton(title: "Fine", systemImage: "checkmark", kind: .secondary, action: onDone)
            Spacer()
        }
    }

    private func resultView(_ result: SessionReview.ExerciseResult) -> some View {
        let isRepeat: Bool = (proposal?.exerciseType ?? "").contains("repeat")
        let scores: PronScores? = isRepeat ? SessionStats.average(of: session) : nil
        return ScrollView {
            VStack(spacing: 20) {
                Text("Esercizio concluso").font(.largeTitle.bold()).foregroundStyle(AppColor.fg)
                    .accessibilityAddTraits(.isHeader)
                if result.itemsAttempted > 0 {
                    Text("\(result.firstAttemptCorrect) su \(result.itemsAttempted) corrette")
                        .font(.title2.bold())
                        .foregroundStyle(AppColor.accent)
                    VStack(alignment: .leading, spacing: 6) {
                        detailLine(symbol: "checkmark.circle.fill", color: AppColor.good,
                                   text: "Corrette al primo tentativo: \(result.firstAttemptCorrect)")
                        detailLine(symbol: "arrow.triangle.2.circlepath", color: AppColor.accent,
                                   text: "Corrette dopo un aiuto: \(result.correctAfterHelp)")
                        detailLine(symbol: "pencil.and.outline", color: AppColor.warn,
                                   text: "Da rivedere: \(result.notCorrected)")
                    }
                    .cardStyle()
                } else {
                    Text("Nessuna risposta valutata.").font(.callout).foregroundStyle(AppColor.fgMuted)
                }
                if let scores { ScoreRing(value: scores.overall, label: "Pronuncia") }
                if let onRepeat {
                    BigActionButton(title: "Ripeti l'esercizio", systemImage: "arrow.clockwise", action: onRepeat)
                }
                BigActionButton(title: "Fine", systemImage: "checkmark", kind: .secondary, action: onDone)
            }
        }
    }

    private func detailLine(symbol: String, color: Color, text: String) -> some View {
        Label {
            Text(text).font(.callout).foregroundStyle(AppColor.fg)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
    }
}
