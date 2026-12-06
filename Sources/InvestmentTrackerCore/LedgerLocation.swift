// Where the app keeps its ledger.
import Foundation

public enum LedgerLocation {
    /// ~/Library/Application Support/InvestmentTracker, or INVESTMENT_TRACKER_DATA_DIR when set (used to try the app on a scratch copy).
    public static var appSupportDir: URL {
        if let dir = ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_DATA_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("InvestmentTracker", isDirectory: true)
    }
    /// The app's ledger. Version 2 (issue #2) starts a new file; the first version's `ledger.db` beside it is left
    /// exactly as it was, so going back to that version finds its data.
    public static var ledgerFile: URL { appSupportDir.appendingPathComponent("ledger-v2.db") }
    /// The first version's ledger. Never opened or written by this version.
    public static var version1LedgerFile: URL { appSupportDir.appendingPathComponent("ledger.db") }
    /// Safety copies made before restores. Separate from the first version's `backups` folder, whose files can't
    /// be restored into this version.
    public static var backupsDir: URL { appSupportDir.appendingPathComponent("backups-v2", isDirectory: true) }
}
