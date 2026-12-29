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
        .defaultSize(width: 1320, height: 900)
        // The Meridian layout draws its own sidebar right up to the window's top edge, like a web app, so the
        // system title bar (and its toolbar) is hidden; the traffic lights float over the sidebar's top corner.
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Investment Tracker") { AboutPanel.show() }
            }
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

    /// Quitting saves a box still being typed in (staying open if that is refused), then, with unsaved edits, asks
    /// Save / Discard / Cancel first.
    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        guard model.commitFields() else { return .terminateCancel }
        guard !model.pagesToAskAbout.isEmpty else { return .terminateNow }
        model.confirmLeaving(model.pagesToAskAbout) { ok in NSApp.reply(toApplicationShouldTerminate: ok) }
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
        HStack(spacing: 0) {
            Sidebar()
                .id(model.sidebarRefresh)
                .frame(width: 244)
            Rectangle().fill(Theme.border).frame(width: 1)
            VStack(spacing: 0) {
                DemoBanner()
                BackupReminder()
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.page)
            .overlay(alignment: .bottom) { FieldSavedMessage() }
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 980, minHeight: 640)
        .tint(Theme.accent)
        // The design is a light one: it keeps its look whatever the Mac's appearance.
        .preferredColorScheme(.light)
        .sheet(isPresented: $model.showingSetup) { SetupAssistant() }
        .sheet(item: $model.editingPortalAddress) { InstitutionEditorSheet(target: $0) }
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

/// "Saved", for a moment after a box saves by itself. At the foot of the window, so it also shows when leaving the
/// box's page is what saved it.
struct FieldSavedMessage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.fieldSavedAt != nil {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.good)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(Theme.surface))
                    .overlay(Capsule().strokeBorder(Theme.border))
                    .padding(.bottom, 16)
                    .allowsHitTesting(false)
            }
        }
        .task(id: model.fieldSavedAt) {
            guard model.fieldSavedAt != nil else { return }
            AccessibilityNotification.Announcement("Saved").post()
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { model.fieldSavedAt = nil }
        }
    }
}

/// Shown on every page in demo mode, so made-up figures are never mistaken for real ones.
struct DemoBanner: View {
    var body: some View {
        if LedgerLocation.isDemo && !DemoTour.isOn { // the recorded tour's video says it's a demo itself
            HStack(spacing: 8) {
                Image(systemName: "theatermasks.fill").foregroundStyle(Theme.accent)
                Text("Demo mode").fontWeight(.semibold)
                Text("A made-up household. Your own ledger isn't opened, and changes here are discarded next time.")
                    .foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
            .padding(.horizontal, Theme.pagePadding).frame(height: 36)
            .background(Theme.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        }
    }
}

/// The Meridian sidebar: the app's mark, the pages, and a reminder that the data never leaves this Mac.
struct Sidebar: View {
    @Environment(AppModel.self) private var model

    // The pages scroll in a ScrollView (with the rest pinned below it): the split view takes the title bar's
    // height from the sidebar's scroll view, and without one the window's content slides up under the title bar.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                brand
                VStack(spacing: 2) {
                    ForEach([SidebarItem.dashboard, .enter, .ledger, .accounts]) { SidebarRow(item: $0) }
                }
            }
            .padding(.horizontal, 12).padding(.top, 52) // clear of the traffic lights
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.surface)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach([SidebarItem.backup, .settings]) { SidebarRow(item: $0) }
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(Theme.accent).font(.system(size: 13))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Private by design").font(.system(size: 12, weight: .semibold))
                        Text(backupLine).font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.page))
                .padding(.top, 14)
                .demoTarget("sidebar:private")
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
            .background(Theme.surface)
        }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(light: 0x0F1B2D, dark: 0x0F1B2D))
                Path { p in
                    p.move(to: CGPoint(x: 7, y: 19)); p.addLine(to: CGPoint(x: 12, y: 13))
                    p.addLine(to: CGPoint(x: 16, y: 16)); p.addLine(to: CGPoint(x: 22, y: 9))
                }
                .stroke(Color(light: 0x3DDC97, dark: 0x3DDC97), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Investment Tracker").font(.system(size: 14, weight: .semibold))
                Text(LedgerLocation.isDemo ? "Demo household" : "Private ledger").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 8)
    }

    private var backupLine: String {
        guard let s = model.backupStatus else { return "Stored only on this Mac." }
        guard s.lastBackupAt != nil, let d = s.daysSince else { return "Stored only on this Mac. Not backed up yet." }
        return "Stored only on this Mac. Backed up \(d == 0 ? "today" : d == 1 ? "yesterday" : "\(d) days ago")."
    }
}

private struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let item: SidebarItem
    @State private var hovering = false

    var body: some View {
        let on = (model.section ?? .dashboard) == item
        Button { model.section = item } label: {
            HStack(spacing: 12) {
                Image(systemName: item.symbol).font(.system(size: 14)).frame(width: 18)
                Text(item.rawValue).font(.system(size: 13, weight: on ? .semibold : .medium))
                Spacer(minLength: 0)
                if model.hasUnsavedEdits(item) {
                    Text("Unsaved").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.warn)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.warnSoft))
                }
            }
            .foregroundStyle(on ? Theme.accent : Theme.ink.opacity(0.78))
            .padding(.horizontal, 10).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.accentSoft : hovering ? Theme.track : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
        .demoTarget("sidebar:\(item.rawValue)")
    }
}
