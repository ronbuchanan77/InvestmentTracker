import LedgerCore
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var dim: ChartDimension = .total
    @State private var range: ChartRange = .oneYear
    @State private var isolated: String?
    @State private var pinned: String?
    @State private var hovered: String?
    @State private var importNoticeDismissed = false

    var body: some View {
        if let latest = model.latest {
            ScrollView { content(latest).padding(20) }
                .navigationTitle("Dashboard")
        } else {
            ContentUnavailableView {
                Label("No balances recorded yet", systemImage: "chart.line.uptrend.xyaxis")
            } actions: {
                Button("Enter your first month") { model.section = .enter }.buttonStyle(.borderedProminent)
            }
            .navigationTitle("Dashboard")
        }
    }

    @ViewBuilder
    private func content(_ latest: SeriesPoint) -> some View {
        let visible = range.slice(model.series)
        let keys = dim.keys(in: visible)
        let shown = isolated.map { keys.contains($0) ? [$0] : keys } ?? keys

        VStack(alignment: .leading, spacing: 16) {
            if let r = model.importReport, !importNoticeDismissed {
                HStack {
                    Label("Copied your ledger from the web app: \(r.months) months, \(r.balances) balances, every month's total checked.",
                          systemImage: "checkmark.seal")
                    Spacer()
                    Button("Dismiss") { importNoticeDismissed = true }.buttonStyle(.borderless)
                }
                .font(.callout).padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.good.opacity(0.12)))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(Fmt.money(latest.totalCents, decimals: false))
                        .font(.system(size: 34, weight: .semibold)).monospacedDigit()
                    Text(Fmt.monthLabel(latest.month)).foregroundStyle(.secondary)
                    if latest.momCents != nil {
                        Text("\(Fmt.signedMoney(latest.momCents)) (\(Fmt.signedPct(latest.momPct))) vs last month")
                            .foregroundStyle(Theme.change(latest.momCents)).monospacedDigit()
                    }
                    if latest.incomplete { Badge("Incomplete month", warn: true) }
                }
                Text("Assets only, in CAD. Each point is a month-end snapshot.").font(.callout).foregroundStyle(.secondary)
            }

            Card {
                HStack {
                    Picker("Break down by", selection: $dim) {
                        ForEach(ChartDimension.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .onChange(of: dim) { isolated = nil; hovered = nil }
                    Spacer()
                    Picker("Time range", selection: $range) {
                        ForEach(ChartRange.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                NetWorthChart(points: visible, dim: dim, keys: keys, shown: shown, hovered: $hovered, pinned: $pinned)
                    .frame(height: 360)
                if dim != .total { legend(keys) }
            }

            Card { ChangeChartView(series: model.series, months: range.rawValue) }

            if let pinned, let detail = model.series.first(where: { $0.month == pinned }) {
                Card { BreakdownView(point: detail, onClose: { self.pinned = nil }, onOpen: { model.showInLedger(pinned) }) }
            }
        }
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
                    Text(a.institution)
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
