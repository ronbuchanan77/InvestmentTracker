import Foundation
import LedgerCore
import Observation

/// Owns the open ledger and the data the views show. Everything runs on the main actor: the ledger is small.
@MainActor @Observable
final class AppModel {
    private(set) var ledger: LedgerService?
    private(set) var series: [SeriesPoint] = []
    private(set) var accounts: [Account] = []
    private(set) var importReport: ImportReport?
    var errorMessage: String?

    var latest: SeriesPoint? { series.last }

    /// Opens the Mac app's ledger. On first launch, copies the web app's ledger into place first (read-only on its side).
    func open() {
        let file = LedgerLocation.ledgerFile
        do {
            try FileManager.default.createDirectory(at: LedgerLocation.appSupportDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path),
               FileManager.default.fileExists(atPath: LedgerLocation.webAppLedgerFile.path) {
                importReport = try Importer.copyLedger(from: LedgerLocation.webAppLedgerFile, to: file)
            }
            ledger = try LedgerService(path: file.path)
            try reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reload() throws {
        guard let ledger else { return }
        series = try ledger.buildSeries()
        accounts = try ledger.listAccounts()
    }
}
