import SwiftData
import SwiftUI

private struct AreaItem: Identifiable {
    let id: String          // chiave della metrica
    let title: String
    let criterion: AssessmentProfile.Criterion
}

private struct RingItem: Identifiable {
    let id: String
    let title: String
    let value: Int
}

/// Profilo di un test di livello: livelli per area, punteggi, punti deboli, suoni critici, consiglio per il tutor.
struct AssessmentProfileView: View {
    let result: AssessmentResult
    /// Vero subito dopo il test: mostra il pulsante finale.
    let isFresh: Bool
    let onPrimary: (() -> Void)?

    @Environment(\.modelContext) private var context
    @Query(sort: \AssessmentResult.takenAt, order: .reverse) private var allResults: [AssessmentResult]
    @State private var player = SpeechPlayer()

    private var previous: AssessmentResult? {
        allResults.first(where: { $0.isCompleted && $0.takenAt < result.takenAt && $0.profile != nil })
    }

    var body: some View {
        ScrollView {
            if let profile = result.profile {
                VStack(alignment: .leading, spacing: 16) {
                    header(profile)
                    areasSection(profile)
                    scoresSection
                    weakPointsSection(profile)
                    soundsSection(profile)
                    adviceSection(profile)
                    notesSection(profile)
                    primaryButton
                }
                .padding(16)
            } else {
                Text("Profilo non disponibile.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
                    .padding(16)
            }
        }
        .screenBackground()
        .navigationTitle("Profilo")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Intestazione e livelli

    private func header(_ profile: AssessmentProfile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if isFresh {
                Text("Il tuo profilo").appFont(.largeTitle, weight: .bold).foregroundStyle(AppColor.fg)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 12) {
                CEFRBadge(level: profile.overall.level)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Livello complessivo").appFont(.headline).foregroundStyle(AppColor.fg)
                    Text(Fmt.day(result.takenAt)).appFont(.callout).foregroundStyle(AppColor.fgMuted)
                }
            }
        }
    }

    private func areaItems(_ profile: AssessmentProfile) -> [AreaItem] {
        [
            AreaItem(id: "pronunciation", title: "Pronuncia", criterion: profile.areas.pronunciation),
            AreaItem(id: "fluency", title: "Fluenza", criterion: profile.areas.fluency),
            AreaItem(id: "grammar", title: "Grammatica", criterion: profile.areas.grammar),
            AreaItem(id: "lexis", title: "Lessico", criterion: profile.areas.lexis),
            AreaItem(id: "listening", title: "Ascolto", criterion: profile.areas.listening),
        ]
    }

    private func areasSection(_ profile: AssessmentProfile) -> some View {
        let items: [AreaItem] = areaItems(profile)
        let columns: [GridItem] = [GridItem(.adaptive(minimum: 140), spacing: 12)]
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Livelli per area")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(items) { (item: AreaItem) in
                    areaCell(item)
                }
            }
        }
    }

    private func areaCell(_ item: AreaItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title).appFont(.callout).foregroundStyle(AppColor.fgMuted)
            HStack(spacing: 8) {
                CEFRBadge(level: item.criterion.level, large: false)
                areaDelta(item)
            }
        }
        .cardStyle()
    }

    @ViewBuilder
    private func areaDelta(_ item: AreaItem) -> some View {
        if let prev = previous, let now = item.criterion.value,
           let before = AssessmentAnalytics.metrics(of: prev)[item.id] {
            let calibration: NoiseCalibration? = AssessmentAnalytics.currentCalibration(in: context)
            DeltaLabel(
                change: AssessmentAnalytics.change(metric: item.id, from: before, to: now, calibration: calibration),
                isLevel: true
            )
        }
    }

    // MARK: Punteggi

    private var ringItems: [RingItem] {
        var out: [RingItem] = []
        guard let raw = result.rawMetrics else { return out }
        let accuracy: [Double] = [raw.reading?.accuracy, raw.speaking?.accuracy].compactMap { $0 }
        let prosody: [Double] = [raw.reading?.prosody, raw.speaking?.prosody].compactMap { $0 }
        let fluency: [Double] = [raw.reading?.fluency, raw.speaking?.fluency].compactMap { $0 }
        if let v = Self.mean(accuracy) { out.append(RingItem(id: "accuracy", title: "Pronuncia", value: v)) }
        if let v = Self.mean(prosody) { out.append(RingItem(id: "prosody", title: "Prosodia", value: v)) }
        if let v = Self.mean(fluency) { out.append(RingItem(id: "fluency", title: "Fluenza", value: v)) }
        if let v = raw.listeningClosedPercent { out.append(RingItem(id: "listening", title: "Ascolto", value: Int(v.rounded()))) }
        if let v = raw.gramItemsPercent { out.append(RingItem(id: "grammar", title: "Grammatica", value: Int(v.rounded()))) }
        if let v = raw.lexisItemsPercent { out.append(RingItem(id: "lexis", title: "Lessico", value: Int(v.rounded()))) }
        return out
    }

    private static func mean(_ values: [Double]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sum: Double = values.reduce(0, +)
        return Int((sum / Double(values.count)).rounded())
    }

    @ViewBuilder
    private var scoresSection: some View {
        let items: [RingItem] = ringItems
        if !items.isEmpty {
            let columns: [GridItem] = [GridItem(.adaptive(minimum: 76), spacing: 12)]
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Punteggi")
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(items) { (item: RingItem) in
                        ScoreRing(value: item.value, label: item.title)
                    }
                }
            }
        }
    }

    // MARK: Punti deboli, suoni, consiglio

    @ViewBuilder
    private func weakPointsSection(_ profile: AssessmentProfile) -> some View {
        let items: [AssessmentProfile.ActiveWeakPoint] = profile.activeWeakPoints
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Punti deboli attivi")
                ForEach(items, id: \.key) { (w: AssessmentProfile.ActiveWeakPoint) in
                    CorrectionCard(original: w.exampleOriginal, corrected: w.exampleCorrected,
                                   categoryId: w.category, explanation: w.patternLabel)
                }
            }
        }
    }

    @ViewBuilder
    private func soundsSection(_ profile: AssessmentProfile) -> some View {
        let items: [AssessmentProfile.CriticalSound] = profile.criticalSounds
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Suoni critici")
                ForEach(items, id: \.ipa) { (s: AssessmentProfile.CriticalSound) in
                    soundRow(s)
                }
            }
        }
    }

    private func soundRow(_ s: AssessmentProfile.CriticalSound) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PhonemeChip(ipa: s.ipa)
                Text(s.words.joined(separator: ", "))
                    .appFont(.body)
                    .foregroundStyle(AppColor.fg)
                    .englishText()
            }
            if let word = s.words.first {
                Button {
                    Task { await player.speakOnce(word, client: ProxyClient.current) }
                } label: {
                    Label("Ascolta", systemImage: "speaker.wave.2.fill").appFont(.callout)
                }
                .frame(minHeight: 44)
            }
        }
        .cardStyle()
    }

    private func adviceSection(_ profile: AssessmentProfile) -> some View {
        let advice = profile.tutorAdvice
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Come ti parlerà il tutor")
            Text("Parlerà a velocità \(Self.speedWord(advice.startSpeed)) con lessico \(Self.vocabWord(advice.vocabularyComplexity)).")
                .appFont(.body)
                .foregroundStyle(AppColor.fg)
            if let notes = advice.notes, !notes.isEmpty {
                Text(notes).appFont(.callout).foregroundStyle(AppColor.fgMuted)
            }
        }
    }

    private static func speedWord(_ raw: String) -> String {
        switch raw {
        case "slow": return "rallentata"
        case "fast": return "sostenuta"
        default: return "normale"
        }
    }

    private static func vocabWord(_ raw: String) -> String {
        switch raw {
        case "b1": return "di base"
        case "c1": return "avanzato"
        default: return "medio"
        }
    }

    // MARK: Note e pulsante

    @ViewBuilder
    private func notesSection(_ profile: AssessmentProfile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !profile.reliability.insufficientSections.isEmpty {
                Text("Alcune parti non erano valutabili: \(profile.reliability.insufficientSections.joined(separator: ", ")).")
                    .appFont(.footnote)
                    .foregroundStyle(AppColor.fgMuted)
            }
            if let prev = previous, prev.rubricVersion != result.rubricVersion || prev.model != result.model {
                Text("La valutazione usa una versione diversa: il confronto è indicativo.")
                    .appFont(.footnote)
                    .foregroundStyle(AppColor.fgMuted)
            }
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        if isFresh, let onPrimary {
            BigActionButton(
                title: result.kind == "baseline" ? "Prima conversazione" : "Fatto",
                systemImage: result.kind == "baseline" ? "bubble.left.and.bubble.right.fill" : "checkmark",
                action: onPrimary
            )
        }
    }
}
