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
    @State private var range: ChartRange = .oneYear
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
        let thisYear = model.goals.first { $0.month.prefix(4) == latest.month.prefix(4) }
            .flatMap { g in goalResults([g], series: model.series).first }

        VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(Fmt.money(latest.totalCents, decimals: false))
                            .font(.system(size: 34, weight: .semibold)).monospacedDigit()
                        if latest.momCents != nil {
                            Text("\(Fmt.signedMoney(latest.momCents)) (\(Fmt.signedPct(latest.momPct))) vs last month")
                                .foregroundStyle(Theme.change(latest.momCents)).monospacedDigit()
                        }
                        if latest.incomplete { Badge("Incomplete month", warn: true) }
                    }
                    if let r = thisYear { goalSummary(r) }
                }

                Card {
                    HStack {
                        Picker("Chart", selection: $tab) {
                            ForEach(DashboardTab.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .demoTarget("dash:tab")
                        Spacer()
                        Picker("Time range", selection: $range) {
                            ForEach(ChartRange.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .demoTarget("dash:range")
                        .opacity(tab == .projection ? 0 : 1) // the projection always uses the last 3 years
                        .disabled(tab == .projection)
                    }
                    Divider()

                    switch tab {
                    case .netWorth:
                        Picker("Break down by", selection: $dim) {
                            ForEach(ChartDimension.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .demoTarget("dash:dim")
                        .onChange(of: dim) { isolated = nil; hovered = nil }
                        NetWorthChart(points: visible, dim: dim, keys: keys, shown: shown, goalLine: goalLine,
                                      hovered: $hovered, pinned: $pinned)
                            .frame(height: chartHeight)
                        if dim != .total { legend(keys) }
                        if !goalLine.isEmpty { GoalLegend() }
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
    }

    /// The goal line for the Net worth chart: total only, 1Y and longer. When the latest year has a goal, the line
    /// runs on to that December so you can see where this year is headed.
    private func netWorthGoalLine(_ visible: [SeriesPoint]) -> [GoalPoint] {
        guard dim == .total, range == .all || range.rawValue >= 12, !model.goals.isEmpty,
              let first = visible.first?.month, let last = visible.last?.month else { return [] }
        let end = model.goals.contains { $0.month.prefix(4) == last.prefix(4) } ? "\(last.prefix(4))-12" : last
        return goalPath(goalPath(model.goals, series: model.series), from: first, to: end)
    }

    private func goalSummary(_ r: GoalResult) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "flag.fill").foregroundStyle(Theme.goal)
            Text("\(String(r.goal.year)) goal \(Fmt.money(r.goal.cents, decimals: false))")
            Button { model.section = .settings } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless).help("Edit goals")
        }
        .font(.callout).monospacedDigit()
    }

    private func legend(_ keys: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(keys.enumerated()), id: \.element) { i, k in
                Button { isolated = isolated == k ? nil : k } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.color(for: k, at: i, in: dim)).frame(width: 9, height: 9)
                        Text(k)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(isolated == k ? Color.accentColor.opacity(0.18) : Color.clear))
                    .overlay(Capsule().strokeBorder(Color.secondary.opacity(isolated == k ? 0.8 : 0.35)))
                    .opacity(isolated == nil || isolated == k ? 1 : 0.5)
                }
                .buttonStyle(.plain)
                .help(isolated == k ? "Show all" : "Show only \(k)")
            }
            if isolated != nil { Button("Show all") { isolated = nil }.buttonStyle(.link).font(.callout) }
        }
        .font(.callout)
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
                    Text(a.owner).fontWeight(.semibold).foregroundStyle(Theme.owner(a.owner))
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
