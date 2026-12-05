import Charts
import LedgerCore
import SwiftUI

/// The Projection tab: the last three years of actual balances, then two projections side by side. The savings
/// plan and how far ahead to look are set on the Settings page.
struct ProjectionChartView: View {
    @Environment(AppModel.self) private var model
    let series: [SeriesPoint]
    var goals: [AnnualGoal] = []
    var plan: SavingsPlan = .standard
    @State private var hovered: Date?

    private enum Line: String, CaseIterable {
        case actual = "Actual", trend = "Past 3-year trend", plan = "Savings plan", goal = "Goal line"
        var color: Color {
            switch self {
            case .actual: Theme.accent; case .trend: Theme.palette[1]; case .plan: Theme.palette[2]; case .goal: Theme.goal
            }
        }
    }

    var body: some View {
        if let p = buildProjection(series, plan: plan) {
            content(p, history: Array(series.suffix(ProjectionSettings.lookbackMonths)))
        } else {
            Text("Record at least two months to see a projection.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func content(_ p: Projection, history: [SeriesPoint]) -> some View {
        let endLabel = Fmt.monthLabel(p.months.last!)
        let trendLeads = p.finalTrend >= p.finalPlan
        let gap = abs(p.finalTrend - p.finalPlan)

        HStack(alignment: .firstTextBaseline) {
            Text("Where you could be in \(plan.horizonYears) \(plan.horizonYears == 1 ? "year" : "years")").font(.title3.weight(.semibold))
            Spacer()
            Text("Ahead by \(endLabel): \(Text(trendLeads ? Line.trend.rawValue : Line.plan.rawValue).foregroundStyle(trendLeads ? Line.trend.color : Line.plan.color).bold()), by \(Fmt.money(gap, decimals: false))")
                .foregroundStyle(.secondary)
        }
        .font(.callout)

        HStack(spacing: 12) {
            summary(.trend, p.finalTrend,
                    "Grows \(Fmt.signedPct(p.trendAnnualRate, digits: 1)) a year, the steady rate that best fits your last \(p.basisMonths) months.")
            summary(.plan, p.finalPlan, plan.summary(from: p.months[0], to: p.months.last!))
        }

        let goalLine = history.isEmpty ? [] : goalPath(goalPath(goals, series: series), from: history[0].month, to: p.months.last!)
        chart(p, history: history, goalLine: goalLine)
        if !goalLine.isEmpty { GoalLegend() }

        HStack(alignment: .firstTextBaseline) {
            Text(caption(p)).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Edit Plan") { model.section = .settings }.buttonStyle(.link).font(.caption)
        }
    }

    private func summary(_ line: Line, _ cents: Int64, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1).fill(line.color).frame(width: 14, height: 3)
                Text(line.rawValue).font(.callout.weight(.semibold))
            }
            Text(Fmt.money(cents, decimals: false)).font(.title2.weight(.semibold)).monospacedDigit()
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(line.color.opacity(0.5)))
    }

    private func caption(_ p: Projection) -> String {
        var s = "Dashed lines are projections from your \(Fmt.monthLabel(p.months[0])) balance, not forecasts."
        if let c = p.crossover { s += " The lines cross in \(Fmt.monthLabel(c))." }
        return s
    }

    private func chart(_ p: Projection, history: [SeriesPoint], goalLine: [GoalPoint]) -> some View {
        let dates = p.months.map(MonthDate.date)
        let hoverIndex = hovered.flatMap { h in dates.indices.min { abs(dates[$0].timeIntervalSince(h)) < abs(dates[$1].timeIntervalSince(h)) } }
        let hoverActual = hovered.flatMap { h in history.min { abs(MonthDate.date($0.month).timeIntervalSince(h)) < abs(MonthDate.date($1.month).timeIntervalSince(h)) } }

        return Chart {
            ForEach(history) { h in
                LineMark(x: .value("Month", MonthDate.date(h.month), unit: .month), y: .value("Balance", h.totalCents.dollars),
                         series: .value("Line", Line.actual.rawValue))
                    .foregroundStyle(Line.actual.color)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.monotone)
            }
            ForEach(p.months.indices, id: \.self) { k in
                LineMark(x: .value("Month", dates[k], unit: .month), y: .value("Balance", p.trendCents[k].dollars),
                         series: .value("Line", Line.trend.rawValue))
                    .foregroundStyle(Line.trend.color)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                LineMark(x: .value("Month", dates[k], unit: .month), y: .value("Balance", p.planCents[k].dollars),
                         series: .value("Line", Line.plan.rawValue))
                    .foregroundStyle(Line.plan.color)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            ForEach(Array(goalLine.enumerated()), id: \.offset) { _, g in
                let date = MonthDate.date(g.month)
                LineMark(x: .value("Month", date, unit: .month), y: .value("Balance", g.cents.dollars),
                         series: .value("Line", Line.goal.rawValue))
                    .foregroundStyle(Theme.goal)
                    .lineStyle(Theme.goalStroke)
            }
            RuleMark(x: .value("Month", dates[0], unit: .month))
                .foregroundStyle(Color.secondary.opacity(0.4))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .annotation(position: .top, alignment: .leading, spacing: 2) {
                    Text("Today").font(.caption2).foregroundStyle(.secondary)
                }
            if let h = hovered {
                let future = h > dates[0]
                RuleMark(x: .value("Month", future ? dates[hoverIndex!] : MonthDate.date(hoverActual!.month), unit: .month))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Group {
                            if future, let k = hoverIndex {
                                tooltip(Fmt.monthLabel(p.months[k]), [(.trend, p.trendCents[k]), (.plan, p.planCents[k])]
                                        + goalRow(goalLine, p.months[k]))
                            } else if let a = hoverActual {
                                tooltip(Fmt.monthLabel(a.month), [(.actual, a.totalCents)] + goalRow(goalLine, a.month))
                            }
                        }
                        .allowsHitTesting(false)
                    }
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel { if let d = value.as(Double.self) { Text(Fmt.axisMoney(Int64((d * 100).rounded()))) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .year)) { _ in
                AxisGridLine().foregroundStyle(.clear)
                AxisTick()
                AxisValueLabel(format: .dateTime.year())
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            guard let plot = proxy.plotFrame else { return }
                            hovered = proxy.value(atX: loc.x - geo[plot].origin.x)
                        case .ended: hovered = nil
                        }
                    }
            }
        }
        .frame(height: 290)
        .padding(.top, 12)
        .accessibilityLabel("Net worth projection")
    }

    private func goalRow(_ line: [GoalPoint], _ month: String) -> [(Line, Int64)] {
        goalValue(line, at: month).map { [(.goal, $0)] } ?? []
    }

    private func tooltip(_ title: String, _ rows: [(Line, Int64)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            ForEach(rows, id: \.0) { line, cents in
                HStack {
                    Circle().fill(line.color).frame(width: 8, height: 8)
                    Text(line.rawValue).foregroundStyle(.secondary)
                    Spacer()
                    Text(Fmt.money(cents, decimals: false)).bold()
                }
            }
        }
        .font(.callout).monospacedDigit()
        .padding(10)
        .frame(width: 270)
        .background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial).shadow(radius: 3))
    }
}
