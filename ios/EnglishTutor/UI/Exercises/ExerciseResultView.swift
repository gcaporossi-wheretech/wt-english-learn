import SwiftUI

/// Esito dell'esercizio: arriva con l'analisi della sessione.
struct ExerciseResultView: View {
    let session: TutorSession
    let proposal: ExerciseProposal?
    let onRepeat: (() -> Void)?
    let onDone: () -> Void
    /// Riavvia l'esercizio usando come esempi le frasi sbagliate di questo esito.
    var onRepeatErrors: ((ExerciseProposal) -> Void)? = nil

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
                Text("Calcolo l'esito…").appFont(.callout).foregroundStyle(AppColor.fgMuted)
            }
        } else if session.analysisState == .done, let review = session.review {
            resultView(review.exerciseResult, review: review)
        } else if session.analysisState == .tooShort {
            centered {
                Text("Esercizio troppo breve per calcolare l'esito.")
                    .appFont(.headline)
                    .multilineTextAlignment(.center)
            }
        } else if session.analysisState == .failed || analysis.errors[session.id] != nil {
            centered {
                Text(analysis.errors[session.id] ?? "Non sono riuscito a calcolare l'esito.")
                    .appFont(.headline)
                    .multilineTextAlignment(.center)
                BigActionButton(title: "Riprova", systemImage: "arrow.clockwise") {
                    Task { await analysis.analyze(session) }
                }
            }
        } else {
            centered {
                ProgressView()
                Text("Calcolo l'esito…").appFont(.callout).foregroundStyle(AppColor.fgMuted)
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

    private func resultView(_ result: SessionReview.ExerciseResult, review: SessionReview) -> some View {
        let isRepeat: Bool = (proposal?.exerciseType ?? "").contains("repeat")
        let scores: PronScores? = isRepeat ? SessionStats.average(of: session) : nil
        return ScrollView {
            VStack(spacing: 12) {
                Text("Esercizio concluso").appFont(.largeTitle, weight: .bold).foregroundStyle(AppColor.fg)
                    .accessibilityAddTraits(.isHeader)
                if result.itemsAttempted > 0 {
                    Text("\(result.firstAttemptCorrect) su \(result.itemsAttempted) corrette")
                        .appFont(.title2, weight: .bold)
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
                    Text("Nessuna risposta valutata.").appFont(.callout).foregroundStyle(AppColor.fgMuted)
                }
                if let scores { ScoreRing(value: scores.overall, label: "Pronuncia") }
                if let onRepeat {
                    repeatButton(result: result, review: review, onRepeat: onRepeat)
                }
                BigActionButton(title: "Fine", systemImage: "checkmark", kind: .secondary, action: onDone)
            }
        }
    }

    @ViewBuilder
    private func repeatButton(result: SessionReview.ExerciseResult, review: SessionReview,
                              onRepeat: @escaping () -> Void) -> some View {
        let hasErrors: Bool = result.itemsAttempted > 0 && result.firstAttemptCorrect < result.itemsAttempted
        if hasErrors, let onErrors = onRepeatErrors, let errorsProposal = proposalFromErrors(review) {
            BigActionButton(title: "Ripeti gli errori", systemImage: "arrow.clockwise") { onErrors(errorsProposal) }
        } else {
            BigActionButton(title: "Ripeti l'esercizio", systemImage: "arrow.clockwise", action: onRepeat)
        }
    }

    /// Stesso punto debole, stesso tipo e stage; gli esempi diventano le frasi sbagliate di questa sessione.
    private func proposalFromErrors(_ review: SessionReview) -> ExerciseProposal? {
        guard let base = proposal else { return nil }
        let matching: [SessionReview.Correction] = review.corrections.filter { (c: SessionReview.Correction) -> Bool in
            c.key == base.weakPointKey
        }
        let source: [SessionReview.Correction] = matching.isEmpty ? review.corrections : matching
        var examples: [ExerciseSpec.Example] = []
        for c in source where !c.original.isEmpty && !c.corrected.isEmpty && examples.count < 4 {
            let said: String = String(WeakPointText.clean(c.original).prefix(120))
            if examples.contains(where: { (e: ExerciseSpec.Example) -> Bool in e.said == said }) { continue }
            let target: String = String(WeakPointText.clean(c.corrected).prefix(120))
            examples.append(ExerciseSpec.Example(said: said, target: target))
        }
        guard !examples.isEmpty else { return nil }
        let spec = ExerciseSpec(
            weakPoint: base.spec.weakPoint,
            category: base.spec.category,
            exerciseType: base.spec.exerciseType,
            stage: base.spec.stage,
            items: base.spec.items,
            examples: examples,
            modelSentences: base.spec.modelSentences
        )
        return ExerciseProposal(
            weakPointKey: base.weakPointKey,
            label: base.label,
            category: base.category,
            categoryTitleIt: base.categoryTitleIt,
            exerciseType: base.exerciseType,
            exerciseTitleIt: base.exerciseTitleIt,
            stage: base.stage,
            items: base.items,
            minutes: base.minutes,
            spec: spec
        )
    }

    private func detailLine(symbol: String, color: Color, text: String) -> some View {
        Label {
            Text(text).appFont(.callout).foregroundStyle(AppColor.fg)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
    }
}
