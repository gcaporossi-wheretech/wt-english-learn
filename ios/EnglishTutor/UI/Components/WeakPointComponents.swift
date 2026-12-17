import SwiftUI

/// Conteggi e tendenza di un punto debole, calcolati dalle occorrenze.
enum WeakPointStats {
    static func count(_ point: WeakPoint, from start: Date, to end: Date) -> Int {
        var total = 0
        for o in point.occurrences where o.date > start && o.date <= end { total += o.count }
        return total
    }

    /// Occorrenze negli ultimi 30 giorni.
    static func recent(_ point: WeakPoint, now: Date = Date()) -> Int {
        count(point, from: now.addingTimeInterval(-30 * 86400), to: now)
    }

    /// 1 = più errori dei 30 giorni precedenti, -1 = meno, 0 = uguale.
    static func trend(_ point: WeakPoint, now: Date = Date()) -> Int {
        let recentCount: Int = recent(point, now: now)
        let before: Int = count(point, from: now.addingTimeInterval(-60 * 86400), to: now.addingTimeInterval(-30 * 86400))
        if recentCount > before { return 1 }
        if recentCount < before { return -1 }
        return 0
    }

    static func statusLabel(_ status: String) -> String {
        switch status {
        case "active": return "Attivo"
        case "monitoring": return "In osservazione"
        case "candidate": return "Candidato"
        case "dormant": return "Dormiente"
        case "resolved": return "Risolto"
        default: return status
        }
    }

    struct WeekBucket: Identifiable {
        let id: Int          // settimane fa
        let count: Int
        var label: String { "\(id)" }
    }

    /// Ultime 8 settimane, dalla più vecchia (7 settimane fa) alla corrente (0).
    static func weeks(_ point: WeakPoint, now: Date = Date()) -> [WeekBucket] {
        var out: [WeekBucket] = []
        for ago in stride(from: 7, through: 0, by: -1) {
            let end = now.addingTimeInterval(-Double(ago) * 7 * 86400)
            let start = end.addingTimeInterval(-7 * 86400)
            out.append(WeekBucket(id: ago, count: count(point, from: start, to: end)))
        }
        return out
    }
}

/// Riga del registro: titolo, categoria, occorrenze recenti, tendenza, stato.
struct WeakPointRow: View {
    let point: WeakPoint

    var body: some View {
        let recent: Int = WeakPointStats.recent(point)
        let trend: Int = WeakPointStats.trend(point)
        VStack(alignment: .leading, spacing: 6) {
            Text(point.label)
                .appFont(.headline)
                .foregroundStyle(AppColor.fg)
                .englishText()
            AdaptiveStack(spacing: 8) {
                CategoryTag(categoryId: point.category)
                Text(recent == 1 ? "1 volta in 30 giorni" : "\(recent) volte in 30 giorni")
                    .appFont(.footnote)
                    .foregroundStyle(AppColor.fgMuted)
                Image(systemName: trendSymbol(trend))
                    .foregroundStyle(AppColor.fgMuted)
                    .accessibilityLabel(trendText(trend))
                if point.status == "active" {
                    Text("Attivo")
                        .appFont(.caption, weight: .bold)
                        .foregroundStyle(AppColor.onAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AppColor.accent, in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func trendSymbol(_ t: Int) -> String {
        if t > 0 { return "arrow.up.right" }
        if t < 0 { return "arrow.down.right" }
        return "minus"
    }

    private func trendText(_ t: Int) -> String {
        if t > 0 { return "In aumento" }
        if t < 0 { return "In calo" }
        return "Stabile"
    }
}
