import Charts
import InvestmentTrackerCore
import SwiftUI

/// Waterfall of net-worth changes: one bar per month for ranges up to a year, one per calendar year beyond that.
struct ChangeChartView: View {
    let series: [SeriesPoint]
    let months: Int
    var chartHeight: CGFloat = 340
    @State private var hovered: String?
    /// The chart's width, so bar labels switch to the compact style before they'd run into each other.
    @State private var width: CGFloat = 800

    var body: some View {
        let (yearly, steps) = buildSteps(series, months: months)
        if steps.isEmpty { EmptyView() } else { content(yearly, steps) }
    }

    @ViewBuilder
    private func content(_ yearly: Bool, _ steps: [ChangeStep]) -> some View {
        let lo = Double(steps.map(\.low).min()!), hi = Double(steps.map(\.high).max()!)
        let pad = max((hi - lo) * 0.08, 10_000)
        let axis = niceAxis(max(0, lo - pad) / 100, (hi + pad) / 100)
        let minBar = (axis.domain.upperBound - axis.domain.lowerBound) * 0.006 // like Recharts' minPointSize
        // About 60 points per bar fits a full "+$12,345 / +1.2%" label; below that use the compact one.
        let dense = steps.count > 14 || width / CGFloat(steps.count) < 60
        let net = steps.reduce(Int64(0)) { $0 + $1.changeCents }
        let base = steps[0].startCents

        HStack(alignment: .firstTextBaseline) {
            Text(yearly ? "Year-over-year change" : "Month-over-month change").font(.title3.weight(.semibold))
            Spacer()
            let netText = Fmt.shortMoney(net) + (base != 0 ? " (\(Fmt.signedPct(Double(net) / Double(base), digits: 1)))" : "")
            Text("Net over this range: \(Text(netText).foregroundStyle(Theme.change(net)).bold())").foregroundStyle(.secondary)
        }
        .font(.callout)

        Chart {
            ForEach(steps) { s in
                let up = s.changeCents >= 0
                BarMark(x: .value("Period", s.label),
                        yStart: .value("From", s.low.dollars),
                        yEnd: .value("To", max(s.high.dollars, s.low.dollars + minBar)))
                    .foregroundStyle(Theme.change(s.changeCents).opacity(hovered == nil || hovered == s.label ? 1 : 0.55))
                    .annotation(position: up ? .top : .bottom, spacing: 3) {
                        VStack(spacing: 0) {
                            Text(dense ? Fmt.compactMoney(s.changeCents) : Fmt.shortMoney(s.changeCents)).fontWeight(.semibold)
                            if let p = s.pct {
                                Text(Fmt.signedPct(p, digits: 1)).foregroundStyle(Theme.change(s.changeCents))
                            }
                        }
                        .font(.system(size: dense ? 9 : 11)).monospacedDigit()
                    }
            }
            if let h = hovered, let s = steps.first(where: { $0.label == h }) {
                RuleMark(x: .value("Period", s.label))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        StepTooltip(step: s).allowsHitTesting(false)
                    }
            }
        }
        .chartXSelection(value: $hovered)
        .chartYScale(domain: axis.domain)
        .chartYAxis {
            AxisMarks(position: .leading, values: axis.ticks) { value in
                AxisGridLine()
                AxisValueLabel { if let d = value.as(Double.self) { Text(Fmt.axisMoney(Int64((d * 100).rounded()))) } }
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisValueLabel(orientation: dense ? .verticalReversed : .horizontal)
            }
        }
        .frame(height: chartHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(.top, 20) // room for labels above the tallest bar
    }
}

struct StepTooltip: View {
    let step: ChangeStep
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(step.label).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                tooltipRow(step.from.map(Fmt.monthLabel) ?? "Start", Text(Fmt.money(step.startCents)))
                tooltipRow(Fmt.monthLabel(step.to), Text(Fmt.money(step.endCents)))
                tooltipRow("Change", Text(Fmt.signedMoney(step.changeCents)).bold().foregroundStyle(Theme.change(step.changeCents)),
                           note: Text("(\(Fmt.signedPct(step.pct)))").bold().foregroundStyle(Theme.change(step.changeCents)))
            }
            if step.incomplete { Badge("Includes an incomplete month", warn: true) }
        }
        .font(.callout).monospacedDigit()
        .padding(10)
        .frame(width: 280)
        .background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial).shadow(radius: 3))
    }
}
