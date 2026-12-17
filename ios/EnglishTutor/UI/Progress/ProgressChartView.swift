import Charts
import SwiftData
import SwiftUI

enum ProgressMetric: String, CaseIterable, Identifiable {
    case overall, pronunciation, fluency, listening, grammar, lexis, prosody, accuracy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overall: return "Livello"
        case .pronunciation: return "Pronuncia"
        case .fluency: return "Fluenza"
        case .listening: return "Ascolto"
        case .grammar: return "Grammatica"
        case .lexis: return "Lessico"
        case .prosody: return "Prosodia"
        case .accuracy: return "Accuratezza"
        }
    }

    /// Livelli CEFR (1,0-5,0) oppure punteggi grezzi 0-100.
    var isLevel: Bool {
        self != .prosody && self != .accuracy
    }
}

private struct MetricPoint: Identifiable {
    let id: UUID
    let date: Date
    let value: Double
    let rubric: String
    let model: String
    /// false per i test fatti con una versione di rubrica precedente: non si confrontano con quelli attuali.
    var current: Bool = true
}

/// Grafico di una metrica nel tempo (Swift Charts). `results` è in ordine cronologico.
struct ProgressChartView: View {
    let results: [AssessmentResult]

    @Environment(\.modelContext) private var context
    @State private var metric: ProgressMetric = .overall
    @State private var selectedDate: Date?

    private var points: [MetricPoint] {
        var out: [MetricPoint] = []
        for r in results {
            let values: [String: Double] = AssessmentAnalytics.metrics(of: r)
            if let v = values[metric.rawValue] {
                out.append(MetricPoint(id: r.id, date: r.takenAt, value: v, rubric: r.rubricVersion, model: r.model,
                                       current: AssessmentAnalytics.isCurrent(r)))
            }
        }
        return out
    }

    private var domain: ClosedRange<Double> {
        metric.isLevel ? 1.0...5.0 : 0.0...100.0
    }

    private var yValues: [Double] {
        metric.isLevel ? [1.0, 2.0, 3.0, 4.0, 5.0] : [0.0, 25.0, 50.0, 75.0, 100.0]
    }

    var body: some View {
        let pts: [MetricPoint] = points
        let baseline: Double? = AssessmentAnalytics.baselineMetrics(in: context)[metric.rawValue]
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "Progressi")
                Picker("Metrica", selection: $metric) {
                    ForEach(ProgressMetric.allCases) { (m: ProgressMetric) in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.menu)
            }
            if pts.isEmpty {
                Text("Nessun dato per questa metrica.")
                    .appFont(.callout)
                    .foregroundStyle(AppColor.fgMuted)
            } else {
                chart(pts, baseline: baseline)
                detail(pts, baseline: baseline)
            }
            if results.count == 1 {
                Text("Il grafico si riempie dal secondo test.")
                    .appFont(.footnote)
                    .foregroundStyle(AppColor.fgMuted)
            }
        }
        .cardStyle()
    }

    // MARK: Grafico

    private func chart(_ pts: [MetricPoint], baseline: Double?) -> some View {
        let markers: [Date] = rubricMarkers(pts)
        return Chart {
            ForEach(pts) { (p: MetricPoint) in
                LineMark(x: .value("Data", p.date), y: .value("Valore", p.value))
                    .foregroundStyle(AppColor.accent)
                PointMark(x: .value("Data", p.date), y: .value("Valore", p.value))
                    .foregroundStyle(AppColor.accent)
            }
            if let baseline {
                RuleMark(y: .value("Partenza", baseline))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(AppColor.fgMuted)
                    .annotation(position: .top, alignment: .leading) {
                        Text("Partenza").appFont(.caption2).foregroundStyle(AppColor.fgMuted)
                    }
            }
            ForEach(markers, id: \.self) { (d: Date) in
                RuleMark(x: .value("Rubrica", d))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(AppColor.warn.opacity(0.6))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Rubrica aggiornata").appFont(.caption2).foregroundStyle(AppColor.warn)
                    }
            }
        }
        .chartYScale(domain: domain)
        .chartXSelection(value: $selectedDate)
        .chartYAxis {
            AxisMarks(values: yValues) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let d = value.as(Double.self) {
                        Text(axisText(d))
                    }
                }
            }
        }
        .frame(minHeight: 220)
        .accessibilityLabel("Grafico: \(metric.title)")
        .accessibilityValue(accessibilitySummary(pts))
    }

    private func axisText(_ value: Double) -> String {
        if metric.isLevel { return AssessmentScoring.level(forValue: value) }
        return "\(Int(value))"
    }

    private func valueText(_ value: Double) -> String {
        if metric.isLevel { return AssessmentScoring.level(forValue: value) }
        return "\(Int(value.rounded()))"
    }

    private func accessibilitySummary(_ pts: [MetricPoint]) -> String {
        pts.map { (p: MetricPoint) -> String in "\(Fmt.day(p.date)): \(valueText(p.value))" }.joined(separator: ". ")
    }

    private func rubricMarkers(_ pts: [MetricPoint]) -> [Date] {
        guard pts.count >= 2 else { return [] }
        var out: [Date] = []
        for i in 1..<pts.count {
            let a = pts[i - 1]
            let b = pts[i]
            if (!a.rubric.isEmpty && !b.rubric.isEmpty && a.rubric != b.rubric) || (!a.model.isEmpty && !b.model.isEmpty && a.model != b.model) {
                out.append(b.date)
            }
        }
        return out
    }

    // MARK: Selezione

    private func selectedPoint(_ pts: [MetricPoint]) -> MetricPoint? {
        guard let date = selectedDate else { return pts.last }
        return pts.min { (a: MetricPoint, b: MetricPoint) -> Bool in
            abs(a.date.timeIntervalSince(date)) < abs(b.date.timeIntervalSince(date))
        }
    }

    @ViewBuilder
    private func detail(_ pts: [MetricPoint], baseline: Double?) -> some View {
        if let p = selectedPoint(pts) {
            let calibration: NoiseCalibration? = AssessmentAnalytics.currentCalibration(in: context)
            let index: Int = pts.firstIndex(where: { $0.id == p.id }) ?? 0
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Fmt.day(p.date)): \(valueText(p.value))")
                    .appFont(.callout, weight: .bold)
                    .foregroundStyle(AppColor.fg)
                if let baseline, index > 0, p.current {
                    deltaRow(title: "Rispetto alla partenza:", from: baseline, to: p.value, calibration: calibration)
                }
                if index > 0 {
                    if pts[index - 1].current == p.current {
                        deltaRow(title: "Rispetto al test precedente:", from: pts[index - 1].value, to: p.value, calibration: calibration)
                    } else {
                        Text("Il test precedente usava una versione diversa del test: nessun confronto.")
                            .appFont(.footnote)
                            .foregroundStyle(AppColor.fgMuted)
                    }
                }
                if calibration == nil {
                    Text("La soglia di rumore è provvisoria finché non hai fatto due test iniziali: leggi le variazioni come indicative.")
                        .appFont(.footnote)
                        .foregroundStyle(AppColor.fgMuted)
                }
            }
        }
    }

    private func deltaRow(title: String, from: Double, to: Double, calibration: NoiseCalibration?) -> some View {
        let change: AssessmentAnalytics.Change = AssessmentAnalytics.change(
            metric: metric.rawValue, from: from, to: to, calibration: calibration
        )
        return HStack(spacing: 8) {
            Text(title).appFont(.footnote).foregroundStyle(AppColor.fgMuted)
            DeltaLabel(change: change, isLevel: metric.isLevel)
        }
    }
}
