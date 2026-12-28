import Charts
import InvestmentTrackerCore
import SwiftUI

/// Line chart of net worth over time, optionally split by owner / institution / tax bucket.
/// Hover shows a tooltip for the nearest month; click pins that month's account breakdown. Without a mouse, each
/// point speaks its values and the Dashboard's picker under the chart pins the month.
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

    /// Breakdowns are drawn as stacked areas, so the chart shows both the total and how it's divided over time.
    private var stacked: Bool { dim != .total }

    /// The y-axis: from zero for stacked areas, tight around the line (and the goal path) for the total.
    private var axis: (domain: ClosedRange<Double>, ticks: [Double]) {
        if stacked {
            let hi = points.map { p in shown.reduce(Int64(0)) { $0 + (dim.split(p)[$1] ?? 0) } }.max() ?? 0
            return niceAxis(0, max(hi.dollars * 1.03, 1))
        }
        let vals = points.map(\.totalCents.dollars) + goalLine.map(\.cents.dollars)
        let lo = vals.min() ?? 0, hi = vals.max() ?? 1
        let pad = max((hi - lo) * 0.06, 1000)
        return niceAxis(max(0, lo - pad), hi + pad)
    }

    var body: some View {
        let axis = axis
        Chart {
            if stacked {
                ForEach(shown, id: \.self) { key in
                    ForEach(points) { p in
                        AreaMark(x: .value("Month", MonthDate.date(p.month), unit: .month),
                                 y: .value("Balance", dim.split(p)[key]?.dollars ?? 0), stacking: .standard)
                            .foregroundStyle(by: .value("Series", key))
                            .interpolationMethod(.monotone)
                            .opacity(0.92)
                    }
                }
            } else {
                ForEach(points) { p in
                    AreaMark(x: .value("Month", MonthDate.date(p.month), unit: .month),
                             yStart: .value("Base", axis.domain.lowerBound), yEnd: .value("Balance", p.totalCents.dollars))
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.18), Theme.accent.opacity(0.0)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Month", MonthDate.date(p.month), unit: .month), y: .value("Balance", p.totalCents.dollars),
                             series: .value("Series", "Net worth"))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.25, lineJoin: .round))
                }
                if let p = hoveredPoint {
                    PointMark(x: .value("Month", MonthDate.date(p.month), unit: .month), y: .value("Balance", p.totalCents.dollars))
                        .foregroundStyle(Theme.accent)
                        .symbolSize(70)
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
                    .foregroundStyle(Theme.ink.opacity(0.3))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTooltip(point: p, dim: dim, goalCents: goalValue(goalLine, at: p.month)).allowsHitTesting(false)
                    }
            }
        }
        .chartForegroundStyleScale(domain: keys, range: keys.indices.map { Theme.color(for: keys[$0], at: $0, in: dim) })
        .chartLegend(.hidden)
        .chartYScale(domain: axis.domain)
        .chartYAxis {
            AxisMarks(position: .leading, values: axis.ticks) { value in
                AxisGridLine().foregroundStyle(Theme.border)
                AxisValueLabel { if let d = value.as(Double.self) { Text(Fmt.axisMoney(Int64((d * 100).rounded()))) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 8)) { _ in
                AxisGridLine().foregroundStyle(.clear)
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
        // VoiceOver gets one element a month, saying what hovering shows.
        .accessibilityRepresentation {
            VStack {
                ForEach(points) { p in
                    Text(Fmt.monthLabel(p.month)).accessibilityValue(spoken(p))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Net worth chart")
        }
    }

    private func spoken(_ p: SeriesPoint) -> String {
        if stacked { return shown.map { spokenChartValue(p, series: $0, in: dim) }.joined(separator: "; ") }
        return spokenChartValue(p, goalCents: goalValue(goalLine, at: p.month))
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
            Text(Fmt.monthLabel(point.month)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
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
                    let keys = dim.keys(in: [point], ownerOrder: Theme.ownerOrder)
                    ForEach(Array(keys.enumerated()), id: \.element) { i, k in
                        let v = dim.split(point)[k] ?? 0
                        GridRow {
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2).fill(Theme.color(for: k, at: i, in: dim)).frame(width: 8, height: 8)
                                Text(k).foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(Fmt.money(v)).gridColumnAlignment(.trailing)
                            Text(point.totalCents != 0 ? String(format: "%.1f%%", Double(v) / Double(point.totalCents) * 100) : "")
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            Text("Click to pin the account breakdown.").font(.caption).foregroundStyle(Theme.footnote).padding(.top, 2)
        }
        .font(.callout).monospacedDigit()
        .frame(width: 300)
        .tooltipCard()
    }
}
