// Where the app keeps its ledger.
import Foundation

public enum LedgerLocation {
    /// True when the app was started with `-demo` (or `--demo`): it then opens a made-up ledger (DemoLedger) kept
    /// in its own folder, and never opens or touches the real one.
    public static let isDemo = CommandLine.arguments.dropFirst().contains { $0 == "-demo" || $0 == "--demo" }

    /// ~/Library/Application Support/InvestmentTracker, or INVESTMENT_TRACKER_DATA_DIR when set (used to try the app
    /// on a scratch copy). In demo mode, the `Demo` folder inside it.
    public static var appSupportDir: URL {
        let base: URL
        if let dir = ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_DATA_DIR"], !dir.isEmpty {
            base = URL(fileURLWithPath: dir, isDirectory: true)
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("InvestmentTracker", isDirectory: true)
        }
        return isDemo ? base.appendingPathComponent("Demo", isDirectory: true) : base
    }
    /// The app's ledger. Version 2 (issue #2) starts a new file; the first version's `ledger.db` beside it is left
    /// exactly as it was, so going back to that version finds its data.
    public static var ledgerFile: URL { appSupportDir.appendingPathComponent("ledger-v2.db") }
    /// Amounts typed or captured but not yet saved (see DraftStore).
    public static var draftsFile: URL { appSupportDir.appendingPathComponent("enter-drafts.json") }
    /// The first version's ledger. Never opened or written by this version.
    public static var version1LedgerFile: URL { appSupportDir.appendingPathComponent("ledger.db") }
    /// Safety copies made before restores. Separate from the first version's `backups` folder, whose files can't
    /// be restored into this version.
    public static var backupsDir: URL { appSupportDir.appendingPathComponent("backups-v2", isDirectory: true) }
}
