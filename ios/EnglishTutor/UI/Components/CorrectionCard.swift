import SwiftUI

/// Correzione: originale barrata, forma corretta, categoria, spiegazione, "Ascolta".
struct CorrectionCard: View {
    let original: String
    let corrected: String
    let categoryId: String
    let explanation: String
    let dateText: String?
    let showsListen: Bool

    @State private var player = SpeechPlayer()
    @State private var isSpeaking = false

    init(original: String, corrected: String, categoryId: String, explanation: String,
         dateText: String? = nil, showsListen: Bool = true) {
        self.original = original
        self.corrected = corrected
        self.categoryId = categoryId
        self.explanation = explanation
        self.dateText = dateText
        self.showsListen = showsListen
    }

    init(correction c: SessionReview.Correction) {
        let text: String = c.explanationIt ?? c.explanation
        self.init(original: c.original, corrected: c.corrected, categoryId: c.category, explanation: text)
    }

    init(occurrence o: ErrorOccurrence, categoryId: String) {
        self.init(original: o.original, corrected: o.corrected, categoryId: categoryId,
                  explanation: o.explanation, dateText: Fmt.day(o.date))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            textBlock
            if showsListen && !corrected.isEmpty {
                Button {
                    listen()
                } label: {
                    Label(isSpeaking ? "Riproduzione…" : "Ascolta", systemImage: "speaker.wave.2.fill")
                        .appFont(.callout)
                }
                .disabled(isSpeaking)
                .frame(minHeight: 44)
            }
        }
        .cardStyle()
    }

    private var textBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                CategoryTag(categoryId: categoryId)
                if let dateText {
                    Spacer()
                    Text(dateText).appFont(.caption).foregroundStyle(AppColor.fgMuted)
                }
            }
            if !original.isEmpty {
                Text(original)
                    .appFont(.body)
                    .strikethrough()
                    .foregroundStyle(AppColor.warn)
                    .englishText()
            }
            if !corrected.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(AppColor.good).accessibilityHidden(true)
                    Text(corrected).appFont(.body).foregroundStyle(AppColor.good).englishText()
                }
            }
            if !explanation.isEmpty {
                Text(explanation).appFont(.callout).foregroundStyle(AppColor.fgMuted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    private var spokenLabel: String {
        var text = ""
        if !original.isEmpty { text += "Hai detto: \(original). " }
        if !corrected.isEmpty { text += "Meglio: \(corrected). " }
        text += Taxonomy.shared.titleIt(categoryId) + ". " + explanation
        return text
    }

    private func listen() {
        isSpeaking = true
        Task {
            await player.speakOnce(corrected, client: ProxyClient.current)
            isSpeaking = false
        }
    }
}
