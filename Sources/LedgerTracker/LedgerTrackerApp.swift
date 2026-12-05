import AppKit
import LedgerCore
import SwiftUI

@main
struct LedgerTrackerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Ledger Tracker", id: "main") {
            ContentView()
                .environment(model)
                .task { model.open() }
        }
        .defaultSize(width: 1100, height: 720)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Also behave like a normal app when launched straight from `swift run` (outside the .app bundle).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard", enter = "Enter balances", ledger = "Ledger", accounts = "Accounts",
         capture = "Capture from portal", backup = "Backup & restore"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .dashboard: "chart.line.uptrend.xyaxis"
        case .enter: "square.and.pencil"
        case .ledger: "list.bullet.rectangle"
        case .accounts: "building.columns"
        case .capture: "globe"
        case .backup: "externaldrive"
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var section: SidebarItem? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $section) { s in
                Label(s.rawValue, systemImage: s.symbol).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            switch section ?? .dashboard {
            case .dashboard: DashboardPlaceholder()
            case let other:
                ContentUnavailableView(other.rawValue, systemImage: other.symbol,
                                       description: Text("Coming in a later phase of the Mac app."))
            }
        }
        .alert("Couldn't open the ledger", isPresented: .constant(model.errorMessage != nil)) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

/// Phase 1 stand-in for the dashboard: proves the ledger opened and the numbers are right.
struct DashboardPlaceholder: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            if let p = model.latest {
                Section("Net worth") {
                    LabeledContent("Latest month", value: Format.month(p.month))
                    LabeledContent("Total", value: Format.money(p.totalCents))
                    if let mom = p.momCents {
                        LabeledContent("Change from last month",
                                       value: Format.money(mom, signed: true) + (p.momPct.map { "  (" + Format.percent($0) + ")" } ?? ""))
                    }
                    if p.incomplete { Label("\(p.missing.count) account(s) missing this month", systemImage: "exclamationmark.triangle") }
                }
                Section("By owner") {
                    ForEach(p.byOwner.sorted { $0.value > $1.value }, id: \.key) { LabeledContent($0.key, value: Format.money($0.value)) }
                }
            } else {
                Text("No balances recorded yet.")
            }
            Section("Ledger") {
                LabeledContent("Months recorded", value: "\(model.series.count)")
                if let first = model.series.first, let last = model.series.last {
                    LabeledContent("Range", value: "\(Format.month(first.month)) – \(Format.month(last.month))")
                }
                LabeledContent("Accounts", value: "\(model.accounts.filter(\.active).count) active, \(model.accounts.count) total")
                LabeledContent("File", value: LedgerLocation.ledgerFile.path)
                if let r = model.importReport {
                    Label("Copied from the web app just now: \(r.months) months, \(r.balances) balances; every month's total checked.",
                          systemImage: "checkmark.seal")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Dashboard")
    }
}

enum Format {
    static func money(_ cents: Int64, signed: Bool = false) -> String {
        let v = Decimal(cents) / 100
        var s = v.formatted(.currency(code: "CAD").locale(Locale(identifier: "en_CA")))
        if signed && cents > 0 { s = "+" + s }
        return s
    }
    static func percent(_ p: Double) -> String {
        (p > 0 ? "+" : "") + p.formatted(.percent.precision(.fractionLength(1)))
    }
    static func month(_ ym: String) -> String {
        let parts = ym.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let d = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) else { return ym }
        return d.formatted(.dateTime.month(.wide).year())
    }
}
