import AppKit
import InvestmentTrackerCore
import SwiftUI

@main
struct InvestmentTrackerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window(LedgerLocation.isDemo ? "Investment Tracker — Demo" : "Investment Tracker", id: "main") {
            ContentView()
                .environment(model)
                .background(WindowCloseGuard(model: model))
                .task {
                    delegate.model = model
                    model.open()
                    // A sheet asked for while the window is still being put on screen is dropped, so the setup
                    // assistant waits until the window is up.
                    try? await Task.sleep(for: .milliseconds(400))
                    model.showSetupIfNeeded()
                    DemoTour.shared.start(model)
                }
        }
        .defaultSize(width: 1180, height: 820)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Enter Balances") { model.section = .enter }.keyboardShortcut("n", modifiers: .command)
                Divider()
                Button("Back Up…") { model.backUpWithPanel() }.keyboardShortcut("b", modifiers: .command)
                Button("Restore from Backup…") { model.section = .backup }
                Divider()
                Button("Setup Assistant…") { model.showingSetup = true }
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
    weak var model: AppModel?

    /// Quitting with unsaved edits asks Save / Discard / Cancel first.
    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, !model.pagesWithUnsavedEdits.isEmpty else { return .terminateNow }
        model.confirmLeaving(model.pagesWithUnsavedEdits) { ok in NSApp.reply(toApplicationShouldTerminate: ok) }
        return .terminateLater
    }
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
                    .demoTarget("sidebar:\(s.rawValue)")
                    .badge(model.hasUnsavedEdits(s) ? Text("Unsaved").foregroundStyle(Theme.warn) : nil)
                    .tag(s)
            }
            .id(model.sidebarRefresh)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                DemoBanner()
                BackupReminder()
                detail
            }
        }
        .sheet(isPresented: $model.showingSetup) { SetupAssistant() }
        .modifier(ErrorAlert(active: !model.showingSetup))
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

/// Shown on every page in demo mode, so made-up figures are never mistaken for real ones.
struct DemoBanner: View {
    var body: some View {
        if LedgerLocation.isDemo && !DemoTour.isOn { // the recorded tour's video says it's a demo itself
            HStack {
                Image(systemName: "theatermasks.fill").foregroundStyle(Theme.accent)
                Text("Demo mode: a made-up household's ledger. Your own ledger isn't opened, and changes here are discarded the next time the demo starts.")
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Theme.accent.opacity(0.12))
        }
    }
}
