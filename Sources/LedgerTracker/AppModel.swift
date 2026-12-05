import Foundation
import LedgerCore
import Observation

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

/// Owns the open ledger and the data the views show. Everything runs on the main actor: the ledger is small.
@MainActor @Observable
final class AppModel {
    private(set) var ledger: LedgerService?
    private(set) var series: [SeriesPoint] = []
    private(set) var accounts: [Account] = []
    private(set) var importReport: ImportReport?
    var errorMessage: String?

    /// Sidebar selection and the month the Ledger view shows, so other views can jump there.
    var section: SidebarItem? = .dashboard
    var ledgerMonth: String = Fmt.currentMonth()

    var latest: SeriesPoint? { series.last }

    /// Opens the Mac app's ledger. On first launch, copies the web app's ledger into place first (read-only on its side).
    func open() {
        guard ledger == nil else { return }
        let file = LedgerLocation.ledgerFile
        do {
            try FileManager.default.createDirectory(at: LedgerLocation.appSupportDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path),
               FileManager.default.fileExists(atPath: LedgerLocation.webAppLedgerFile.path) {
                importReport = try Importer.copyLedger(from: LedgerLocation.webAppLedgerFile, to: file)
            }
            ledger = try LedgerService(path: file.path)
            try reload()
            if let last = series.last?.month { ledgerMonth = last }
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

    func showInLedger(_ month: String) {
        ledgerMonth = month
        section = .ledger
    }
}
