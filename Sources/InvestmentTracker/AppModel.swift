import AppKit
import Foundation
import UniformTypeIdentifiers
import InvestmentTrackerCore
import Observation

enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard", enter = "Enter balances", ledger = "Ledger", accounts = "Accounts",
         backup = "Backup & restore", settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .dashboard: "chart.line.uptrend.xyaxis"
        case .enter: "square.and.pencil"
        case .ledger: "list.bullet.rectangle"
        case .accounts: "building.columns"
        case .backup: "externaldrive"
        case .settings: "gearshape"
        }
    }
}

/// Owns the open ledger and the data the views show. Everything runs on the main actor: the ledger is small.
@MainActor @Observable
final class AppModel {
    private(set) var ledger: LedgerService?
    private(set) var series: [SeriesPoint] = []
    private(set) var accounts: [Account] = []
    /// Annual goals for the total balance, oldest year first.
    private(set) var goals: [AnnualGoal] = []
    /// The savings plan behind the Projection tab.
    private(set) var plan: SavingsPlan = .standard
    /// Unsaved edits on the Settings page; kept here so they survive switching pages. nil when nothing is pending.
    var settingsDraft: SettingsDraft?
    /// Unsaved amounts typed into the Ledger table: month → account ID → text. Held until Save; kept here so
    /// they survive switching pages. Only cells the user changed are present.
    var ledgerDrafts: [String: [String: String]] = [:]
    var hasUnsavedLedgerEdits: Bool { ledgerDrafts.values.contains { !$0.isEmpty } }
    private(set) var importReport: ImportReport?
    private(set) var backupStatus: BackupStatus?
    var errorMessage: String?

    /// The page showing. Remembered between launches. Change pages through `section`, which asks first when
    /// the page being left has unsaved edits.
    var shownSection: SidebarItem? = SidebarItem(rawValue: UserDefaults.standard.string(forKey: "section") ?? "") ?? .dashboard {
        didSet { UserDefaults.standard.set(shownSection?.rawValue, forKey: "section") }
    }
    /// Sidebar selection, so other views can jump to a page. Setting it leaves the current page only once any unsaved
    /// edits there are saved or discarded (see UnsavedChanges.swift); if the user cancels, the page stays.
    var section: SidebarItem? {
        get { shownSection }
        set {
            guard newValue != shownSection else { return }
            confirmLeaving([shownSection ?? .dashboard]) { [weak self] ok in
                if ok { self?.shownSection = newValue } else { self?.sidebarRefresh += 1 }
            }
        }
    }
    /// The sidebar List moves its highlight before asking about unsaved edits; when the user cancels, the selection
    /// it reads back hasn't changed, so it keeps the wrong row highlighted. Bumping this rebuilds it on the shown page.
    var sidebarRefresh = 0
    /// True while the Save / Discard / Cancel question is showing.
    var confirmingLeave = false
    /// The main window, for showing that question as a sheet. Set by WindowCloseGuard.
    @ObservationIgnored weak var window: NSWindow?
    /// The month the Ledger view shows, so other views can jump there.
    /// Bumped by Edit ▸ Find Account (⌘F) so the Accounts page focuses its search box.
    var findAccount = 0
    var ledgerMonth: String = Fmt.currentMonth()

    var latest: SeriesPoint? { series.last }

    /// Portal capture browser and the Enter balances page's working state.
    let portal = Portal()
    let enter = EnterSession()

    init() {
        enter.model = self
        portal.parse = { [unowned self] inst, payload in self.parse(inst, payload) }
        portal.onStable = { [unowned self] profile, payload, parsed in
            self.enter.receive(profile, payload, parsed)
        }
    }

    /// Parses a portal page with the current capture settings.
    func parse(_ inst: Institution, _ payload: PagePayload) -> ParseResult {
        let cfg = (try? ledger?.captureConfig()) ?? (toleranceCents: 5, names: ["Ron": "RONALD BUCHANAN", "Mel": "MELANIE BUCHANAN"])
        switch inst {
        case .sunlife: return parseSunLife(payload, toleranceCents: cfg.toleranceCents)
        case .aligned: return parseAligned(payload, names: holderNames(cfg.names))
        }
    }

    /// Sanitized diagnostics for the latest capture, saved where the user chooses.
    func saveDiagnostics() {
        let names = holderNames((try? ledger?.captureConfig().names) ?? [:])
        let text = diagnosticsReport(log: portal.log, payload: enter.latest?.payload, parsed: enter.latest?.parsed,
                                     names: names, accessIds: PortalProfile.accessIds)
        let panel = NSSavePanel()
        panel.title = "Save Capture Diagnostics"
        panel.nameFieldStringValue = "capture-diagnostics_\(Backup.stamp()).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8) }
        catch { errorMessage = error.localizedDescription }
    }

    /// Opens the Mac app's ledger. On first launch, copies the web app's ledger into place first (read-only on its side).
    func open() {
        guard ledger == nil else { return }
        let file = LedgerLocation.ledgerFile
        do {
            try LedgerLocation.moveLegacyFolderIfNeeded()
            try FileManager.default.createDirectory(at: LedgerLocation.appSupportDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path),
               FileManager.default.fileExists(atPath: LedgerLocation.webAppLedgerFile.path) {
                importReport = try Importer.copyLedger(from: LedgerLocation.webAppLedgerFile, to: file)
            }
            ledger = try LedgerService(path: file.path)
            try reload()
            ledgerMonth = Fmt.currentMonth() // the ledger opens on this month (#5)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Bumped after every change, so views that read the ledger directly know to refresh.
    private(set) var revision = 0

    func reload() throws {
        guard let ledger else { return }
        series = try ledger.buildSeries()
        accounts = try ledger.listAccounts()
        goals = try ledger.annualGoals()
        plan = try ledger.savingsPlan()
        backupStatus = try ledger.backupStatus()
        revision += 1
    }

    /// Runs a change, then reloads. Returns false (and shows the error) if it failed.
    @discardableResult
    func change(_ body: (LedgerService) throws -> Void) -> Bool {
        guard let ledger else { return false }
        do { try body(ledger); try reload(); return true }
        catch { errorMessage = error.localizedDescription; try? reload(); return false }
    }

    /// Runs a ledger call, turning a thrown error into the alert.
    func attempt<T>(_ body: (LedgerService) throws -> T) -> T? {
        guard let ledger else { return nil }
        do { return try body(ledger) } catch { errorMessage = error.localizedDescription; return nil }
    }

    func month(_ m: String) -> MonthData? { attempt { try $0.getMonth(m) } }
    func audit(_ m: String, _ accountId: String) -> [AuditEntry] { attempt { try $0.getAudit(m, accountId) } ?? [] }

    // ----- backup & restore -----

    /// Asks where to save, then writes the backup. Returns the file written, or nil if cancelled or failed.
    @discardableResult
    func backUpWithPanel() -> URL? {
        guard let ledger else { return nil }
        let panel = NSSavePanel()
        panel.title = "Back Up Ledger"
        panel.nameFieldStringValue = Backup.suggestedName()
        panel.allowedContentTypes = [UTType(filenameExtension: "db") ?? .data]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try Backup.backUp(ledger, to: url)
            try reload()
            return url
        } catch { errorMessage = error.localizedDescription; return nil }
    }

    /// Asks for a backup file to restore. Validation happens before the user is asked to confirm.
    func chooseRestoreFile() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose a Ledger Backup"
        panel.allowedContentTypes = [UTType(filenameExtension: "db") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do { try Backup.validate(url); return url }
        catch { errorMessage = error.localizedDescription; return nil }
    }

    /// Replaces the ledger with `file`. Returns the safety copy of the previous ledger.
    func restore(from file: URL) -> URL? {
        guard let current = ledger else { return nil }
        do {
            let r = try Backup.restore(from: file, replacing: current, backupsDir: LedgerLocation.backupsDir)
            ledger = r.ledger
            importReport = nil
            settingsDraft = nil // the restored ledger has its own settings
            ledgerDrafts = [:]  // and its own balances
            try reload()
            ledgerMonth = Fmt.currentMonth() // the ledger opens on this month (#5)
            portal.stop()
            enter.load(enter.month) // the Enter page was showing the old ledger's month
            return r.safetyCopy
        } catch {
            // restore() reopened the previous file if the swap failed; open whatever is there now.
            ledger = try? LedgerService(path: LedgerLocation.ledgerFile.path)
            try? reload()
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func findAccountCommand() {
        section = .accounts
        findAccount += 1
    }

    /// File ▸ Copy Again from Web App…: replaces this ledger with a fresh, checked copy of the web app's ledger
    /// (read-only there). A safety copy of the current ledger is saved first, as with a restore.
    func recopyFromWebApp() {
        let src = LedgerLocation.webAppLedgerFile
        guard ledger != nil else { return }
        guard FileManager.default.fileExists(atPath: src.path) else {
            errorMessage = "The web app's ledger wasn't found at \(src.path)."; return
        }
        let ask = NSAlert()
        ask.messageText = "Replace this ledger with the web app's latest?"
        ask.informativeText = "Everything here is replaced by a fresh copy of the web app's ledger, checked month by month. A safety copy of the current ledger is saved first, so this can be undone from Backup & restore. The web app's file is only read."
        ask.addButton(withTitle: "Copy Again")
        ask.addButton(withTitle: "Cancel")
        guard ask.runModal() == .alertFirstButtonReturn else { return }

        let temp = LedgerLocation.backupsDir.appendingPathComponent(".webapp-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: temp) }
        let report: ImportReport
        do { report = try Importer.copyLedger(from: src, to: temp) }
        catch { errorMessage = error.localizedDescription; return }
        guard let safety = restore(from: temp) else { return }
        importReport = report

        let done = NSAlert()
        done.messageText = "Copied the web app's ledger"
        done.informativeText = "\(report.months) months, \(report.accounts) accounts and \(report.balances) balances. Every month's total matches the web app. The previous ledger was saved as \(safety.lastPathComponent)."
        done.runModal()
    }

    func showInLedger(_ month: String) {
        ledgerMonth = month
        section = .ledger
    }
}
