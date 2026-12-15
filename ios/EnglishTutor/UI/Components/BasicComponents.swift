import SwiftUI

// Componenti piccoli del design system (docs/ux-ui.md §3).

/// Anello 0-100 con numero al centro.
struct ScoreRing: View {
    let value: Int
    let label: String

    var body: some View {
        let clamped: Int = min(max(value, 0), 100)
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(AppColor.fgMuted.opacity(0.2), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: CGFloat(clamped) / 100.0)
                    .stroke(Score.color(clamped), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(clamped)")
                    .font(.title2.bold().monospacedDigit())
                    .foregroundStyle(AppColor.fg)
            }
            .frame(width: 72, height: 72)
            Text(label)
                .font(.caption)
                .foregroundStyle(AppColor.fgMuted)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(clamped) su 100, \(Score.word(clamped))")
    }
}

/// Punteggio in capsula, per i posti stretti.
struct ScoreChip: View {
    let label: String
    let value: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(AppColor.fg)
            Text("\(value)").font(.footnote.bold().monospacedDigit()).foregroundStyle(Score.color(value))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Score.color(value).opacity(0.14), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value) su 100, \(Score.word(value))")
    }
}

/// Livello CEFR ("B2+"). `level` nil = area non valutabile.
struct CEFRBadge: View {
    let level: String?
    var large: Bool = true

    var body: some View {
        let text: String = level ?? "n/d"
        let spoken: String = level.map { $0.replacingOccurrences(of: "+", with: " più") } ?? "non valutabile"
        let font: Font = large ? Font.title2.bold() : Font.headline
        Text(text)
            .font(font)
            .foregroundStyle(AppColor.accent)
            .padding(.horizontal, large ? 16 : 10)
            .padding(.vertical, large ? 8 : 4)
            .background(AppColor.accent.opacity(0.12), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Livello \(spoken)")
    }
}

/// Nome della categoria di errore (titolo italiano dalla tassonomia).
struct CategoryTag: View {
    let categoryId: String

    var body: some View {
        Text(Taxonomy.shared.titleIt(categoryId))
            .font(.caption.bold())
            .foregroundStyle(AppColor.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(AppColor.accent.opacity(0.12), in: Capsule())
    }
}

/// Suono con punteggio: "/θ/ 52".
struct PhonemeChip: View {
    let ipa: String
    var score: Int? = nil

    var body: some View {
        let text: String = score.map { "/\(ipa)/ \($0)" } ?? "/\(ipa)/"
        Text(text)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(AppColor.warn)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(AppColor.warn.opacity(0.14), in: Capsule())
            .accessibilityLabel("Suono \(ipa)")
    }
}

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(AppColor.fg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Passi del test o dell'onboarding.
struct StepIndicator: View {
    let current: Int       // 1-based
    let total: Int
    var label: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(1...max(total, 1), id: \.self) { (i: Int) in
                    Capsule()
                        .fill(i <= current ? AppColor.accent : AppColor.fgMuted.opacity(0.25))
                        .frame(height: 6)
                }
            }
            if let label {
                Text(label).font(.footnote).foregroundStyle(AppColor.fgMuted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Passo \(current) di \(total)")
    }
}

/// Banner in cima alla schermata (offline, token mancante, ...).
struct StateBanner: View {
    let message: String
    let systemImage: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(AppColor.warn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(message).font(.callout).foregroundStyle(AppColor.fg)
                if let actionTitle, let action {
                    Button(actionTitle, action: action).font(.callout.bold())
                }
            }
        }
        .cardStyle()
    }
}

/// Stile dei pulsanti grandi (altezza minima 60).
struct BigButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = kind == .primary ? AppColor.accent : (kind == .destructive ? AppColor.bad.opacity(0.12) : AppColor.accent.opacity(0.12))
        let text: Color = kind == .primary ? AppColor.onAccent : (kind == .destructive ? AppColor.bad : AppColor.accent)
        return configuration.label
            .font(.headline)
            .foregroundStyle(text)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 60)
            .padding(.horizontal, 16)
            .background(fill, in: RoundedRectangle(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.75 : 1.0)
    }
}

struct BigActionButton: View {
    let title: String
    let systemImage: String
    var kind: BigButtonStyle.Kind = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(BigButtonStyle(kind: kind))
    }
}

/// Variazione rispetto a un test precedente. Nessun rosso per i cali.
struct DeltaLabel: View {
    let change: AssessmentAnalytics.Change
    let isLevel: Bool

    var body: some View {
        switch change {
        case .up(let d):
            label(text: Fmt.signed(d, digits: isLevel ? 1 : 0), symbol: "arrow.up.right", color: AppColor.good)
        case .down(let d):
            label(text: Fmt.signed(d, digits: isLevel ? 1 : 0), symbol: "arrow.down.right", color: AppColor.warn)
        case .stable:
            label(text: "=", symbol: nil, color: AppColor.fgMuted)
        }
    }

    private func label(text: String, symbol: String?, color: Color) -> some View {
        HStack(spacing: 2) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text).monospacedDigit()
        }
        .font(.footnote.bold())
        .foregroundStyle(color)
        .accessibilityLabel(spokenText)
    }

    private var spokenText: String {
        switch change {
        case .up(let d): return "In salita di \(Fmt.signed(d, digits: isLevel ? 1 : 0))"
        case .down(let d): return "In calo di \(Fmt.signed(abs(d), digits: isLevel ? 1 : 0))"
        case .stable: return "Stabile"
        }
    }
}
