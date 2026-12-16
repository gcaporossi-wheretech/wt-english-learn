import SwiftUI

/// Esecuzione di un passo del test: consegna, indicatore vocale e controlli della sezione.
/// Nessun punteggio né correzione durante il test.
struct AssessmentSectionView: View {
    let engine: AssessmentEngine

    var body: some View {
        VStack(spacing: 16) {
            Text(engine.stepTitle)
                .font(.footnote)
                .foregroundStyle(AppColor.fgMuted)
                .multilineTextAlignment(.center)
            ScrollView {
                promptArea
                    .padding(.horizontal, 16)
            }
            noticesView
            VoiceStateIndicator(activity: engine.activity, size: 100)
            Text(activityLabel)
                .font(.callout)
                .foregroundStyle(AppColor.fg)
            if engine.activity == .listening && !engine.partialText.isEmpty {
                Text(engine.partialText)
                    .font(.callout)
                    .italic()
                    .foregroundStyle(AppColor.fgMuted)
                    .lineLimit(3)
                    .padding(.horizontal, 16)
            }
            controls
        }
        .padding(.bottom, 16)
    }

    private var activityLabel: String {
        switch engine.activity {
        case .idle: return ""
        case .playing: return "Ascolta"
        case .listening: return "Ti ascolto"
        case .processing: return "Un momento…"
        }
    }

    // MARK: Consegna

    @ViewBuilder
    private var promptArea: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !engine.instructionText.isEmpty {
                Text(engine.instructionText)
                    .font(.callout)
                    .foregroundStyle(AppColor.fgMuted)
            }
            switch engine.stepKind {
            case .listening:
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(AppColor.accent)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            case .none:
                EmptyView()
            default:
                if !engine.promptText.isEmpty {
                    Text(engine.promptText)
                        .font(.title2)
                        .foregroundStyle(AppColor.fg)
                        .englishText()
                }
            }
            if engine.stepKind == .question {
                optionButtons
            }
            if !engine.outline.isEmpty && (engine.stepKind == .speakingPrep || engine.stepKind == .speaking) {
                outlineView
            }
            if let seconds = engine.secondsRemaining, engine.stepKind == .speaking || engine.stepKind == .speakingPrep {
                Text(engine.stepKind == .speakingPrep ? "Preparati: \(seconds) s" : "Tempo: \(seconds) s")
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(AppColor.accent)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Traccia del parlato: 2-3 punti in inglese, sempre visibili durante la preparazione e la risposta.
    private var outlineView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("You can talk about:")
                .font(.callout.bold())
                .foregroundStyle(AppColor.fg)
                .englishText()
            ForEach(engine.outline, id: \.self) { (point: String) in
                Text("• " + point)
                    .font(.body)
                    .foregroundStyle(AppColor.fg)
                    .englishText()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private var optionButtons: some View {
        VStack(spacing: 12) {
            ForEach(engine.options) { (option: AssessmentForm.Option) in
                Button {
                    engine.choose(option.key)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Text(option.key).font(.headline).foregroundStyle(AppColor.accent)
                        Text(option.text).font(.body).foregroundStyle(AppColor.fg).englishText()
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .cardStyle()
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var noticesView: some View {
        if !engine.notices.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(engine.notices, id: \.self) { (note: String) in
                    Label(note, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(AppColor.warn)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: Controlli

    @ViewBuilder
    private var controls: some View {
        if engine.canReread || engine.canFinish || engine.canSkip || engine.canReplay || engine.canContinue {
            VStack(spacing: 12) {
                if engine.canContinue {
                    BigActionButton(title: "Vai alle domande", systemImage: "arrow.right") { engine.continueToQuestions() }
                }
                if engine.canReplay {
                    BigActionButton(title: "Riascolta (una volta)", systemImage: "arrow.counterclockwise", kind: .secondary) { engine.replayPassage() }
                }
                if engine.canReread {
                    BigActionButton(title: "Rileggi", systemImage: "arrow.counterclockwise", kind: .secondary) { engine.reread() }
                }
                if engine.canFinish {
                    BigActionButton(title: "Ho finito", systemImage: "checkmark", kind: .secondary) { engine.finishSpeaking() }
                }
                if engine.canSkip {
                    BigActionButton(title: "Non so", systemImage: "forward.fill", kind: .secondary) { engine.skip() }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
