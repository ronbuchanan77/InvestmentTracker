import AppKit
import InvestmentTrackerCore
import SwiftUI

@main
struct InvestmentTrackerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Investment Tracker", id: "main") {
            ContentView()
                .environment(model)
                .task { model.open() }
        }
        .defaultSize(width: 1180, height: 820)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Enter Balances") { model.section = .enter }.keyboardShortcut("n", modifiers: .command)
                Divider()
                Button("Back Up…") { model.backUpWithPanel() }.keyboardShortcut("b", modifiers: .command)
                Button("Restore from Backup…") { model.section = .backup }
                Button("Copy Again from Web App…") { model.recopyFromWebApp() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.section = .settings }.keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .textEditing) {
                Button("Find Account") { model.findAccountCommand() }.keyboardShortcut("f", modifiers: .command)
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { i, s in
                    Button(s.rawValue) { model.section = s }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
                Divider()
            }
        }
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

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $model.section) { s in
                // .tag must stay the outermost modifier: under another modifier the List can't see it, falls back
                // to the item's String id, and no longer matches the SidebarItem selection (rows stop responding).
                Label(s.rawValue, systemImage: s.symbol)
                    .badge((s == .settings && model.settingsDirty) || (s == .ledger && model.hasUnsavedLedgerEdits) ? Text("Unsaved").foregroundStyle(Theme.warn) : nil)
                    .tag(s)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                BackupReminder()
                detail
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    @ViewBuilder
    private var detail: some View {
            switch model.section ?? .dashboard {
            case .dashboard: DashboardView()
            case .ledger: LedgerView()
            case .enter: EnterView()
            case .accounts: AccountsView()
            case .backup: BackupView()
            case .settings: SettingsView()
            }
    }
}
