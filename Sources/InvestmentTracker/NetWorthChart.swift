import Charts
import InvestmentTrackerCore
import SwiftUI

/// Line chart of net worth over time, optionally split by owner / institution / tax bucket.
/// Hover shows a tooltip for the nearest month; click pins that month's account breakdown.
struct NetWorthChart: View {
    let points: [SeriesPoint]
    let dim: ChartDimension
    let keys: [String]
    let shown: [String]
    /// The goal line for this window, already cut to it; empty when goals aren't shown.
    var goalLine: [GoalPoint] = []
    @Binding var hovered: String?
    @Binding var pinned: String?

    private var hoveredPoint: SeriesPoint? { hovered.flatMap { h in points.first { $0.month == h } } }
    private var singleScale: Bool { dim == .total || shown.count == 1 }

    var body: some View {
        Chart {
            ForEach(shown, id: \.self) { key in
                ForEach(points) { p in
                    let date = MonthDate.date(p.month)
                    let v = dim.split(p)[key]?.dollars ?? 0
                    LineMark(x: .value("Month", date, unit: .month), y: .value("Balance", v), series: .value("Series", key))
                        .foregroundStyle(by: .value("Series", key))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    if points.count <= 36 {
                        PointMark(x: .value("Month", date, unit: .month), y: .value("Balance", v))
                            .foregroundStyle(by: .value("Series", key))
                            .symbolSize(p.month == hovered ? 60 : 22)
                    }
                }
            }
            ForEach(Array(goalLine.enumerated()), id: \.offset) { _, g in
                let date = MonthDate.date(g.month)
                LineMark(x: .value("Month", date, unit: .month), y: .value("Balance", g.cents.dollars), series: .value("Series", "Goal"))
                    .foregroundStyle(Theme.goal)
                    .lineStyle(Theme.goalStroke)
            }
            if let pinned, points.contains(where: { $0.month == pinned }) {
                RuleMark(x: .value("Month", MonthDate.date(pinned), unit: .month))
                    .foregroundStyle(Theme.accent.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            if let p = hoveredPoint {
                RuleMark(x: .value("Month", MonthDate.date(p.month), unit: .month))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTooltip(point: p, dim: dim, goalCents: goalValue(goalLine, at: p.month)).allowsHitTesting(false)
                    }
            }
        }
        .chartForegroundStyleScale(domain: keys, range: keys.indices.map { Theme.color(for: keys[$0], at: $0, in: dim) })
        .chartLegend(.hidden)
        .chartYScale(domain: .automatic(includesZero: !singleScale))
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel { if let d = value.as(Double.self) { Text(Fmt.axisMoney(Int64((d * 100).rounded()))) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 8)) { _ in
                AxisGridLine().foregroundStyle(.clear)
                AxisTick()
                AxisValueLabel(format: .dateTime.month(.abbreviated).year())
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc): hovered = nearestMonth(loc, proxy, geo)
                        case .ended: hovered = nil
                        }
                    }
                    .onTapGesture { loc in
                        guard let m = nearestMonth(loc, proxy, geo) else { return }
                        pinned = pinned == m ? nil : m
                    }
            }
        }
        .accessibilityLabel("Net worth chart")
    }

    private func nearestMonth(_ loc: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy) -> String? {
        guard let plot = proxy.plotFrame else { return nil }
        let origin = geo[plot].origin
        guard let date: Date = proxy.value(atX: loc.x - origin.x) else { return nil }
        return points.min { abs(MonthDate.date($0.month).timeIntervalSince(date)) < abs(MonthDate.date($1.month).timeIntervalSince(date)) }?.month
    }
}

struct ChartTooltip: View {
    let point: SeriesPoint
    let dim: ChartDimension
    var goalCents: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Fmt.monthLabel(point.month)).font(.headline)
            // One grid for every amount, so the split rows line up with the totals above them.
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                tooltipRow("Net worth", Text(Fmt.money(point.totalCents)).bold())
                tooltipRow("Change vs last month", Text(Fmt.signedMoney(point.momCents)).foregroundStyle(Theme.change(point.momCents)),
                           note: Text("(\(Fmt.signedPct(point.momPct)))").foregroundStyle(Theme.change(point.momCents)))
                if let g = goalCents {
                    tooltipRow("Goal line", Text(Fmt.money(g)).foregroundStyle(Theme.goal))
                    let d = point.totalCents - g
                    tooltipRow(d >= 0 ? "Ahead of goal line" : "Behind goal line", Text(Fmt.money(abs(d))).foregroundStyle(Theme.change(d)))
                }
                if point.incomplete {
                    Badge("Incomplete: \(point.missing.count) account\(point.missing.count > 1 ? "s" : "") missing", warn: true)
                }
                if dim != .total {
                    Divider()
                    ForEach(dim.keys(in: [point], ownerOrder: Theme.ownerOrder), id: \.self) { k in tooltipRow(k, Text(Fmt.money(dim.split(point)[k]))) }
                }
            }
            Text("Click to pin the account breakdown.").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
        }
        .font(.callout).monospacedDigit()
        .padding(10)
        .frame(width: 290)
        .background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial).shadow(radius: 3))
    }
}
