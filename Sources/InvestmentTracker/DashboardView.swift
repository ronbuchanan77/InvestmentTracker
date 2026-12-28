import InvestmentTrackerCore
import SwiftUI

/// The dashboard's chart tabs. Add a case here to add a tab.
enum DashboardTab: String, CaseIterable, Identifiable {
    case netWorth = "Net worth"
    case change = "Change"
    case projection = "Projection"
    var id: String { rawValue }
}

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("dashboardTab") private var tab: DashboardTab = .netWorth
    @State private var dim: ChartDimension = .total
    @State private var range: ChartRange = .all
    @State private var isolated: String?
    @State private var pinned: String?
    @State private var hovered: String?
    /// Height of the visible page, and of everything above and around the chart, so the chart can take the rest.
    @State private var viewportHeight: CGFloat = 0
    @State private var reserved: CGFloat = 240

    /// The chart fills whatever height the window has left over, so the whole dashboard fits without scrolling in
    /// a small window and the chart grows when the window does.
    private var chartHeight: CGFloat {
        Theme.chartHeight(viewportHeight - 2 * Theme.pagePadding, reserving: reserved)
    }

    var body: some View {
        if let latest = model.latest {
            ScrollView { content(latest).padding(Theme.pagePadding) }
                .modifier(BulkImportConfirmation())
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
                .navigationTitle("Dashboard")
                .onChange(of: DemoTour.shared.dim) { if let d = DemoTour.shared.dim { dim = d; hovered = nil } }
                .onChange(of: DemoTour.shared.range) { if let r = DemoTour.shared.range { range = r; hovered = nil } }
                .onAppear { if let d = DemoTour.shared.dim { dim = d }; if let r = DemoTour.shared.range { range = r } }
        } else {
            ContentUnavailableView {
                Label("No balances recorded yet", systemImage: "chart.line.uptrend.xyaxis")
            } description: {
                if model.owners.isEmpty || model.institutions.isEmpty {
                    Text("Start by adding who owns the accounts, where they're held, and the accounts themselves.")
                }
            } actions: {
                if model.owners.isEmpty || model.institutions.isEmpty {
                    Button("Set Up Investment Tracker…") { model.showingSetup = true }.buttonStyle(.borderedProminent)
                } else {
                    Button("Enter your first month") { model.section = .enter }.buttonStyle(.borderedProminent)
                }
            }
            .navigationTitle("Dashboard")
        }
    }

    @ViewBuilder
    private func content(_ latest: SeriesPoint) -> some View {
        let visible = range.slice(model.series)
        let keys = dim.keys(in: visible, ownerOrder: Theme.ownerOrder)
        let shown = isolated.map { keys.contains($0) ? [$0] : keys } ?? keys
        let goalLine = netWorthGoalLine(visible)

        VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                header(latest)
                summaryCards(latest)

                Card(padding: 24, spacing: 16) {
                    HStack(spacing: 12) {
                        SegmentedTabs(options: DashboardTab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                            .demoTarget("dash:tab")
                        Spacer()
                        SegmentedTabs(options: ChartRange.allCases.map { ($0, $0.label) }, selection: $range)
                            .demoTarget("dash:range")
                            .opacity(tab == .projection ? 0 : 1) // the projection always uses the last 3 years
                            .disabled(tab == .projection)
                    }

                    switch tab {
                    case .netWorth where !hasChartHistory(model.series), .change where !hasChartHistory(model.series):
                        NoChartYet().frame(maxWidth: .infinity, minHeight: chartHeight)
                    case .netWorth:
                        HStack(spacing: 6) {
                            ForEach(ChartDimension.allCases) { d in
                                FilterPill(label: d == .total ? "Total" : d.rawValue, selected: dim == d) { dim = d }
                            }
                        }
                        .demoTarget("dash:dim")
                        .onChange(of: dim) { isolated = nil; hovered = nil }
                        NetWorthChart(points: visible, dim: dim, keys: keys, shown: shown, goalLine: goalLine,
                                      hovered: $hovered, pinned: $pinned)
                            .frame(height: chartHeight)
                        breakdownPicker
                        Divider().overlay(Theme.border)
                        legend(keys, latest: latest, goal: !goalLine.isEmpty)
                    case .change:
                        ChangeChartView(series: model.series, months: range.rawValue, chartHeight: chartHeight)
                    case .projection:
                        ProjectionChartView(series: model.series, goals: model.goals, plan: model.plan, chartHeight: chartHeight)
                    }
                }
            }
            // Everything here except the chart itself is what the chart has to leave room for.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                let r = h - chartHeight
                if abs(r - reserved) > 1 { reserved = r }
            }

            if tab == .netWorth, let pinned, let detail = model.series.first(where: { $0.month == pinned }) {
                Card { BreakdownView(point: detail, onClose: { self.pinned = nil }, onOpen: { model.showInLedger(pinned) }) }
            }
        }
        .frame(maxWidth: 1240, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Pins a month's breakdown, as clicking the chart does, from the keyboard or with VoiceOver.
    private var breakdownPicker: some View {
        Picker("Show breakdown for", selection: Binding(
            get: { model.series.contains { $0.month == pinned } ? pinned : nil }, set: { pinned = $0 })) {
            Text("No month").tag(String?.none)
            ForEach(model.series.reversed()) { p in Text(Fmt.monthLabel(p.month)).tag(String?.some(p.month)) }
        }
        .fixedSize()
    }

    private func header(_ latest: SeriesPoint) -> some View {
        let next = Fmt.addMonths(latest.month, 1)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("As of \(Fmt.monthLabel(latest.month))").font(.system(size: 13)).foregroundStyle(Theme.muted)
                Text("Overview").font(.system(size: 24, weight: .semibold)).tracking(-0.4)
            }
            Spacer()
            if latest.incomplete { Badge("Incomplete month", warn: true) }
            if next <= Fmt.currentMonth() {
                Button { model.enterBalances(for: next) } label: {
                    Label("Enter \(Fmt.monthLabel(next)) balances", systemImage: "arrow.right")
                        .labelStyle(TrailingIcon())
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
    }

    @ViewBuilder
    private func summaryCards(_ latest: SeriesPoint) -> some View {
        let year = String(latest.month.prefix(4))
        let base = model.series.last { $0.month < "\(year)-01" }
        let thisYear = model.goals.first { String($0.year) == year }.flatMap { g in goalResults([g], series: model.series).first }
        let projection = buildProjection(model.series, plan: model.plan)

        StatRow {
            StatCard(title: "Net worth", value: Fmt.money(latest.totalCents, decimals: false)) {
                HStack(spacing: 8) {
                    if latest.momCents != nil {
                        ChangeChip(latest.momPct)
                        Text("\(Fmt.shortMoney(latest.momCents ?? 0)) vs \(Fmt.monthLabel(Fmt.addMonths(latest.month, -1)).prefix(3))")
                    } else {
                        Text("First month recorded")
                    }
                }
            }
            if let base {
                let d = latest.totalCents - base.totalCents
                StatCard(title: "Change this year", value: Fmt.shortMoney(d)) {
                    HStack(spacing: 8) {
                        ChangeChip(base.totalCents != 0 ? Double(d) / Double(base.totalCents) : nil, digits: 1)
                        Text("since January 1")
                    }
                }
            }
            if let r = thisYear {
                StatCard(title: "\(year) goal", trailing: Fmt.money(r.goal.cents, decimals: false),
                         value: String(format: "%.1f%%", (r.fractionOfGoal ?? 0) * 100)) {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressTrack(fraction: r.fractionOfGoal ?? 0)
                        Text(goalLine(r, latest))
                    }
                }
            } else {
                StatCard(title: "\(year) goal", value: "Not set") {
                    Button("Set a goal for \(year)") { model.section = .settings }.buttonStyle(.link)
                }
            }
            if let p = projection {
                StatCard(title: "Projected by \(p.months.last!.prefix(4))", value: compact(p.finalPlan)) {
                    Text("On your savings plan")
                }
            }
        }
    }

    private func goalLine(_ r: GoalResult, _ latest: SeriesPoint) -> String {
        let left = r.goal.cents - latest.totalCents
        switch r.status {
        case .met: return "Goal met"
        case .missed: return "Missed by \(Fmt.money(-(r.differenceCents ?? 0), decimals: false))"
        case .ahead: return left > 0 ? "\(Fmt.money(left, decimals: false)) to go · on track" : "Goal reached"
        case .behind: return "\(Fmt.money(max(left, 0), decimals: false)) to go · behind the goal path"
        default: return "\(Fmt.money(max(left, 0), decimals: false)) to go"
        }
    }

    private func compact(_ cents: Int64) -> String {
        let d = Double(cents) / 100
        return d >= 1e6 ? String(format: "$%.2fM", d / 1e6) : Fmt.money(cents, decimals: false)
    }

    /// The goal line for the Net worth chart: total only, 1Y and longer. When the latest year has a goal, the line
    /// runs on to that December so you can see where this year is headed.
    private func netWorthGoalLine(_ visible: [SeriesPoint]) -> [GoalPoint] {
        guard dim == .total, range == .all || range.rawValue >= 12, !model.goals.isEmpty,
              let first = visible.first?.month, let last = visible.last?.month else { return [] }
        let end = model.goals.contains { $0.month.prefix(4) == last.prefix(4) } ? "\(last.prefix(4))-12" : last
        return goalPath(goalPath(model.goals, series: model.series), from: first, to: end)
    }

    /// Under the chart: each series with its latest value and share. Click one to show it alone.
    private func legend(_ keys: [String], latest: SeriesPoint, goal: Bool) -> some View {
        FlowLayout(spacing: 4, lineSpacing: 4) {
            if dim == .total {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.accent).frame(width: 12, height: 12)
                    Text("Net worth").foregroundStyle(Theme.muted)
                    Text(Fmt.money(latest.totalCents, decimals: false)).fontWeight(.semibold).monospacedDigit()
                }
                .padding(.trailing, 16)
                if goal { GoalLegend() }
            } else {
                let split = dim.split(latest)
                ForEach(Array(keys.enumerated()), id: \.element) { i, k in
                    Button { isolated = isolated == k ? nil : k } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(Theme.color(for: k, at: i, in: dim)).frame(width: 12, height: 12)
                            Text(k).foregroundStyle(Theme.muted)
                            Text(Fmt.money(split[k] ?? 0, decimals: false)).fontWeight(.semibold).monospacedDigit()
                            if latest.totalCents != 0 {
                                Text(String(format: "%.1f%%", Double(split[k] ?? 0) / Double(latest.totalCents) * 100))
                                    .foregroundStyle(Theme.muted).monospacedDigit()
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(isolated == k ? Theme.accentSoft : Color.clear))
                        .opacity(isolated == nil || isolated == k ? 1 : 0.45)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(isolated == k ? "Show all" : "Show only \(k)")
                }
                if isolated != nil { Button("Show all") { isolated = nil }.buttonStyle(.link) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: 13))
    }
}

/// Stands in for the net worth and change charts until there's a second month to compare.
private struct NoChartYet: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("Your chart appears after your second month. Have older figures? Load them from a spreadsheet.")
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            BulkLoadMenu()
        }
    }
}

/// A label with its icon after the title, for "Continue →" style buttons.
struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.title; configuration.icon }
    }
}

/// The pinned month's account-by-account breakdown.
struct BreakdownView: View {
    let point: SeriesPoint
    let onClose: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack {
            Text("\(Fmt.monthLabel(point.month)) breakdown").font(.title3.weight(.semibold))
            Spacer()
            Button("Open in Ledger", action: onOpen)
            Button("Close", action: onClose)
        }
        if point.incomplete { Badge("Missing this month: \(point.missing.joined(separator: ", "))", warn: true) }
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
            GridRow {
                Text("Account"); Text("Owner"); Text("Institution"); Text("Tax bucket")
                Text("Balance").gridColumnAlignment(.trailing)
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Divider()
            ForEach(point.accounts) { a in
                GridRow {
                    HStack(spacing: 6) { Text(a.name); if a.adjusted { Badge("Adjusted", warn: true) } }
                    Text(a.owner).fontWeight(.semibold).foregroundStyle(Theme.ownerText(a.owner))
                    InstitutionPill(a.institution)
                    Text(a.bucket)
                    Text(Fmt.money(a.cents)).monospacedDigit()
                }
            }
            Divider()
            GridRow {
                Text("Total").bold(); Color.clear.frame(height: 1); Color.clear.frame(height: 1); Color.clear.frame(height: 1)
                Text(Fmt.money(point.totalCents)).bold().monospacedDigit()
            }
        }
    }
}
