import SwiftUI
import UIKit

/// Colori del design system (docs/ux-ui.md §3), definiti in codice con varianti chiaro e scuro.
enum AppColor {
    static var bg: Color { dynamic(0xF6F7F9, 0x111418) }
    static var surface: Color { dynamic(0xFFFFFF, 0x1A1D22) }
    static var accent: Color { dynamic(0x1F3A5F, 0x7FA7D9) }
    static var onAccent: Color { dynamic(0xFFFFFF, 0x0B1422) }
    static var tutorBubble: Color { dynamic(0xE6EEF7, 0x1C2633) }
    static var fg: Color { dynamic(0x1B1F24, 0xE7E9EC) }
    static var fgMuted: Color { dynamic(0x5B6470, 0x9AA3AD) }
    static var good: Color { dynamic(0x1E7B4A, 0x5CC98C) }
    static var warn: Color { dynamic(0xA8480A, 0xF2A65A) }
    static var bad: Color { dynamic(0xB3261E, 0xFF8A80) }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor(dynamicProvider: { (traits: UITraitCollection) -> UIColor in
            if traits.userInterfaceStyle == .dark { return uiColor(dark) }
            return uiColor(light)
        }))
    }

    private static func uiColor(_ hex: UInt32) -> UIColor {
        let r: CGFloat = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g: CGFloat = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b: CGFloat = CGFloat(hex & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}

/// Soglie dei punteggi 0-100, uguali in tutta l'app: buono >= 80, da migliorare 60-79, da curare < 60.
enum Score {
    static func color(_ value: Int) -> Color {
        if value >= 80 { return AppColor.good }
        if value >= 60 { return AppColor.warn }
        return AppColor.bad
    }

    static func word(_ value: Int) -> String {
        if value >= 80 { return "buono" }
        if value >= 60 { return "da migliorare" }
        return "da curare"
    }
}

/// Formati di data e numero in italiano.
enum Fmt {
    static let locale = Locale(identifier: "it_IT")

    static func day(_ date: Date) -> String {
        let style = Date.FormatStyle(date: .long, time: .omitted, locale: locale)
        return date.formatted(style)
    }

    static func dayTime(_ date: Date) -> String {
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        return date.formatted(style)
    }

    static func month(_ date: Date) -> String {
        let style = Date.FormatStyle(locale: locale).month(.wide).year()
        return date.formatted(style)
    }

    /// "12 min" oppure "meno di 1 min".
    static func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "in corso" }
        let minutes = Int((seconds / 60.0).rounded())
        return minutes < 1 ? "meno di 1 min" : "\(minutes) min"
    }

    /// "03:42".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }

    /// Numero con virgola decimale e segno: "+0,5".
    static func signed(_ value: Double, digits: Int) -> String {
        let text = String(format: "%+.\(digits)f", value)
        return text.replacingOccurrences(of: ".", with: ",")
    }
}

/// Card del design system: superficie, raggio 12, bordo sottile (più marcato con "Aumenta contrasto").
struct CardStyle: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let border: Color = contrast == .increased ? AppColor.fg.opacity(0.3) : Color.primary.opacity(0.08)
        return content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(border, lineWidth: 1))
    }
}

extension View {
    func cardStyle() -> some View { modifier(CardStyle()) }

    /// Frasi inglesi: la voce di VoiceOver le legge in inglese.
    func englishText() -> some View { environment(\.locale, Locale(identifier: "en")) }

    func screenBackground() -> some View { background(AppColor.bg.ignoresSafeArea()) }
}

/// HStack che diventa VStack con i caratteri molto grandi (Dynamic Type da accessibility1).
struct AdaptiveStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        let layout: AnyLayout = typeSize >= .accessibility1
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content() }
    }
}
