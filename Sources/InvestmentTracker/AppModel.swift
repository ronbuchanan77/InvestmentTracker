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
    /// The user's own owners and institutions (with their portal sign-ins), in display order.
    private(set) var owners: [Owner] = []
    private(set) var institutions: [Institution] = []
    /// One tile per portal sign-in, for Enter balances.
    var profiles: [PortalProfile] { PortalProfile.all(institutions) }
    /// True while the first-run setup assistant is showing.
    var showingSetup = false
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
    private(set) var backupStatus: BackupStatus?
    var errorMessage: String?

    /// The page showing. The app always opens on the dashboard. Change pages through `section`, which asks first
    /// when the page being left has unsaved edits.
    var shownSection: SidebarItem? = .dashboard { didSet { if shownSection != .ledger { saveNotice = nil } } }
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
    var ledgerMonth: String = Fmt.currentMonth() { didSet { if ledgerMonth != oldValue { saveNotice = nil } } }
    /// What the save that opened the Ledger did, shown at its top until the user leaves the Ledger, changes its month
    /// or edits a balance.
    var saveNotice: String?
    /// When a box that saves by itself last did, for the brief "Saved" message. nil once that has gone.
    var fieldSavedAt: Date?

    /// Saves whatever is typed in such boxes now, as closing the window or quitting don't take the cursor out.
    /// Returns false if a save was refused; the error alert then says why.
    func commitFields() -> Bool {
        let before = errorMessage
        NotificationCenter.default.post(name: .commitFields, object: self)
        return errorMessage == before
    }

    var latest: SeriesPoint? { series.last }

    /// The institution editor opened over whatever page is showing, by the portal window's "Edit Address".
    var editingPortalAddress: InstitutionEditorSheet.Target?

    /// Portal capture browser and the Enter balances page's working state.
    let portal = Portal()
    let enter = EnterSession()

    init() {
        enter.model = self
        portal.parse = { [unowned self] inst, payload in self.parse(inst, payload) }
        portal.onStable = { [unowned self] profile, payload, parsed in
            self.enter.receive(profile, payload, parsed)
        }
        // No change of page: that would ask to save or discard balances already typed or read.
        portal.onEditAddress = { [unowned self] id in
            editingPortalAddress = .edit(id)
            window?.makeKeyAndOrderFront(nil)
        }
        if LedgerLocation.isDemo { portal.demoPage = { [unowned self] url in DemoPortal.page(url, self) } }
    }

    /// Parses a portal page with the reader its address calls for and the current capture settings.
    func parse(_ p: PortalProfile, _ payload: PagePayload) -> ParseResult {
        let cfg = (try? ledger?.captureConfig()) ?? (toleranceCents: 5, names: [])
        switch p.reader {
        case .sunlife: return parseSunLife(payload, toleranceCents: cfg.toleranceCents)
        case .aligned: return parseAligned(payload, names: cfg.names)
        case .generic: return parseGeneric(payload, accounts: readableAccounts(p))
        }
    }

    /// The accounts a sign-in's page should show: active accounts at its institution that have text to find,
    /// limited (when the sign-in has an owner) to that owner's plus those of owners with no sign-in there.
    func readableAccounts(_ p: PortalProfile) -> [ReadableAccount] {
        let signedIn = Set(institutions.first { $0.id == p.institutionId }?.signIns.compactMap(\.ownerName) ?? [])
        return accounts
            .filter { $0.active && $0.institutionId == p.institutionId && !($0.matchText ?? "").isEmpty }
            .filter { p.owner == nil || $0.owner == p.owner || !signedIn.contains($0.owner) }
            .map { ReadableAccount(id: $0.id, name: $0.displayName, owner: $0.owner, matchText: $0.matchText ?? "") }
    }

    /// Accounts at a sign-in's institution that the generic reader can't look for, because they have no match text.
    func unreadableAccounts(_ p: PortalProfile) -> [Account] {
        accounts.filter { $0.active && $0.institutionId == p.institutionId && ($0.matchText ?? "").isEmpty }
    }

    /// Sanitized diagnostics for the latest capture, saved where the user chooses. Login IDs and the accounts'
    /// match texts are masked as ACCESS_ID, owners' names as NAME_*.
    func saveDiagnostics() {
        let names = (try? ledger?.captureConfig().names) ?? []
        let secrets = institutions.flatMap { $0.signIns.compactMap(\.loginId) } + accounts.compactMap(\.matchText)
        let text = diagnosticsReport(log: portal.log, payload: enter.latest?.payload, parsed: enter.latest?.parsed,
                                     names: names, accessIds: secrets.filter { $0.count >= 4 })
        let panel = NSSavePanel()
        panel.title = "Save Capture Diagnostics"
        panel.nameFieldStringValue = "capture-diagnostics_\(Backup.stamp()).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8) }
        catch { errorMessage = error.localizedDescription }
    }

    /// Opens the ledger, creating an empty one on first launch (or, in demo mode, a fresh demo ledger). The window then opens the setup assistant on a new one.
    func open() {
        guard ledger == nil else { return }
        let file = LedgerLocation.ledgerFile
        do {
            try FileManager.default.createDirectory(at: LedgerLocation.appSupportDir, withIntermediateDirectories: true)
            // Demo mode starts from a fresh made-up ledger every launch (#18).
            ledger = LedgerLocation.isDemo ? try DemoLedger.create(at: file.path) : try LedgerService(path: file.path)
            try reload()
            ledgerMonth = Fmt.currentMonth() // the ledger opens on this month (#5)
            enter.store = DraftStore(file: LedgerLocation.draftsFile)
            if LedgerLocation.isDemo { enter.discardAll() } // the demo ledger is new each launch
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Opens the setup assistant on a ledger that hasn't been set up and has no accounts yet.
    func showSetupIfNeeded() {
        if (try? ledger?.needsSetup()) == true && accounts.isEmpty { showingSetup = true }
    }

    /// Closes the setup assistant for good on this ledger (finished or skipped).
    func finishSetup() {
        change { try $0.markSetupDone() }
        showingSetup = false
    }

    /// Bumped after every change, so views that read the ledger directly know to refresh.
    private(set) var revision = 0

    func reload() throws {
        guard let ledger else { return }
        series = try ledger.buildSeries()
        accounts = try ledger.listAccounts()
        owners = try ledger.listOwners()
        institutions = try ledger.listInstitutions()
        Theme.ownerOrder = owners.map(\.name)
        Theme.ownerSlots = Dictionary(owners.map { ($0.name, Int(max($0.id - 1, 0))) }, uniquingKeysWith: { a, _ in a })
        goals = try ledger.annualGoals()
        plan = try ledger.savingsPlan()
        backupStatus = try ledger.backupStatus()
        revision += 1
        enter.refresh()
    }

    enum ChangeResult { case done, notWritten(Error), writtenNotReloaded(Error) }

    /// Runs a change, then reloads, and tells a change that wasn't made from one that was but couldn't be read back.
    func attemptChange(_ body: (LedgerService) throws -> Void) -> ChangeResult {
        guard let ledger else { return .notWritten(LedgerError(500, "The ledger isn't open.")) }
        do { try body(ledger) } catch { try? reload(); return .notWritten(error) }
        do { try reload(); return .done } catch { try? reload(); return .writtenNotReloaded(error) }
    }

    /// Runs a change, then reloads. Returns false (and shows the error) if either failed.
    @discardableResult
    func change(_ body: (LedgerService) throws -> Void) -> Bool {
        guard ledger != nil else { return false }
        switch attemptChange(body) {
        case .done: return true
        case .notWritten(let error), .writtenNotReloaded(let error): errorMessage = error.localizedDescription; return false
        }
    }

    /// Runs a ledger call, turning a thrown error into the alert.
    func attempt<T>(_ body: (LedgerService) throws -> T) -> T? {
        guard let ledger else { return nil }
        do { return try body(ledger) } catch { errorMessage = error.localizedDescription; return nil }
    }

    func month(_ m: String) -> MonthData? { attempt { try $0.getMonth(m) } }
    func audit(_ m: String, _ accountId: String) -> [AuditEntry] { attempt { try $0.getAudit(m, accountId) } ?? [] }

    // ----- deleting what was entered by mistake -----

    /// Deletes a month's balances, after a safety copy. Unsaved Ledger amounts for that month go with it.
    func deleteMonth(_ month: String) {
        guard change({ _ = try Backup.deleteMonth(month, from: $0, backupsDir: LedgerLocation.backupsDir) }) else { return }
        ledgerDrafts[month] = nil
        saveNotice = nil
    }

    /// True when an account has no balance in any month, so it can be deleted.
    func hasNoBalances(_ accountId: String) -> Bool {
        !series.contains { $0.accounts.contains { $0.id == accountId } }
    }

    /// Deletes an account that has no balances, and anything typed for it in the Ledger. Returns the error's text.
    func deleteAccount(_ id: String) -> String? {
        if let error = tryChange({ try $0.deleteAccount(id) }) { return error }
        ledgerDrafts = ledgerDrafts.compactMapValues { month in
            let rest = month.filter { $0.key != id }
            return rest.isEmpty ? nil : rest
        }
        return nil
    }

    // ----- bulk load of past balances (#19) -----

    /// A checked CSV waiting for the user to confirm loading it.
    var pendingBulkImport: (file: String, plan: BulkImport.Plan)?

    /// Asks where to save, then writes an empty template for the accounts set up now. Returns the file written.
    @discardableResult
    func exportBulkTemplate() -> URL? {
        let panel = NSSavePanel()
        panel.title = "Export Bulk Load Template"
        panel.nameFieldStringValue = "balances-template.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let csv = BulkImport.template(accounts: accounts, months: BulkImport.defaultMonths(before: Fmt.currentMonth()))
        do { try csv.write(to: url, atomically: true, encoding: .utf8); return url }
        catch { errorMessage = error.localizedDescription; return nil }
    }

    /// Asks for a filled-in template and checks it. Problems show in the alert; a clean file waits in `pendingBulkImport`.
    func chooseBulkImportFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Filled-in Template"
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            guard let plan = attempt({ try $0.planBulkImport(text) }) else { return }
            if plan.canSave { pendingBulkImport = (url.lastPathComponent, plan) }
            else { errorMessage = "Nothing was loaded.\n" + plan.errors.joined(separator: "\n") }
        } catch { errorMessage = error.localizedDescription }
    }

    /// Saves the confirmed file. Returns how many balances were added or changed.
    @discardableResult
    func commitBulkImport() -> Int? {
        guard let plan = pendingBulkImport?.plan else { return nil }
        pendingBulkImport = nil
        var saved: Int?
        change { saved = try $0.commitBulkImport(plan) }
        if saved != nil { saveNotice = nil } // its total may no longer be the table's
        return saved
    }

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

    /// Asks for a backup file to restore. `restoreRequest` checks it before the user is asked to confirm.
    func chooseRestoreFile() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose a Ledger Backup"
        panel.allowedContentTypes = [UTType(filenameExtension: "db") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    struct RestoreRequest { let file: URL; let title: String; let message: String }

    /// What to ask before restoring `file`. nil (with the problem in the error alert) if it can't be restored.
    func restoreRequest(_ file: URL) -> RestoreRequest? {
        do {
            let summary = try Backup.summary(of: file)
            return RestoreRequest(file: file, title: "Replace your ledger with “\(Backup.safetyCopyLabel(file))”?",
                                  message: Backup.restoreMessage(summary, unsavedChanges: !pagesWithUnsavedEdits.isEmpty || enter.hasKeptDrafts))
        } catch { errorMessage = error.localizedDescription; return nil }
    }

    /// Replaces the ledger with `file`. Returns the safety copy of the previous ledger.
    func restore(from file: URL) -> URL? {
        guard let current = ledger else { return nil }
        do {
            let r = try Backup.restore(from: file, replacing: current, backupsDir: LedgerLocation.backupsDir)
            ledger = r.ledger
            settingsDraft = nil // the restored ledger has its own settings
            ledgerDrafts = [:]  // and its own balances
            enter.discardAll()  // including amounts kept for later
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

    func showInLedger(_ month: String) {
        ledgerMonth = month
        section = .ledger
    }

    /// The Dashboard's "Enter <month> balances" button. Amounts already typed for that month stay; unsaved ones for
    /// another month (a portal capture can leave some) are saved or discarded first.
    func enterBalances(for month: String) {
        if enter.page != nil, enter.month == month { section = .enter; return }
        confirmLeaving([.enter]) { [self] ok in
            guard ok else { return }
            enter.load(month)
            section = .enter
        }
    }

    /// Enter balances' Save button: saves, then opens the month in the Ledger.
    func saveEnteredBalances() {
        // Leave the box being edited first: closing it after the save would put its amount back as unsaved.
        window?.makeFirstResponder(nil)
        guard let s = enter.save() else { return }
        showInLedger(s.month)
        saveNotice = month(s.month).map { InvestmentTrackerCore.saveNotice($0, changed: s.isFirst ? nil : s.changed) }
    }

    /// Enter balances' Revert and Clear buttons: back to the saved amounts. It leaves the box being edited first, as
    /// Save does.
    func revertEnteredBalances() {
        window?.makeFirstResponder(nil)
        enter.discard()
    }
}
