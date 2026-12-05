// One-time copy of the web app's ledger into the Mac app's own folder.
// The web app's file is opened read-only and never written to.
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
    /// Where the data lived while the app was called Ledger Tracker.
    public static var legacyAppSupportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LedgerTracker", isDirectory: true)
    }
    /// Moves the data folder from its Ledger Tracker location to the Investment Tracker one, once.
    /// Does nothing when INVESTMENT_TRACKER_DATA_DIR is set, when the new folder already exists or when there is no old one.
    public static func moveLegacyFolderIfNeeded() throws {
        let fm = FileManager.default
        guard ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_DATA_DIR"]?.isEmpty ?? true,
              !fm.fileExists(atPath: appSupportDir.path),
              fm.fileExists(atPath: legacyAppSupportDir.path) else { return }
        try fm.moveItem(at: legacyAppSupportDir, to: appSupportDir)
    }
    /// The Mac app's own ledger.
    public static var ledgerFile: URL { appSupportDir.appendingPathComponent("ledger.db") }
    public static var backupsDir: URL { appSupportDir.appendingPathComponent("backups", isDirectory: true) }
    /// The web app's ledger (source of the one-time copy).
    public static var webAppLedgerFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/ledger-tracker/data/ledger.db")
    }
}

public struct ImportReport: Sendable {
    public let source: String
    public let months: Int
    public let accounts: Int
    public let balances: Int
    public let auditEntries: Int
    /// Months whose total differs between source and copy. Must be empty.
    public let mismatches: [String]
    public var ok: Bool { mismatches.isEmpty }
}

public enum Importer {
    /// Copies `source` to `destination` (which must not exist yet) and checks the copy against the source:
    /// integrity check, row counts per table, and every month's total. On any failure nothing is left at `destination`.
    @discardableResult
    public static func copyLedger(from source: URL, to destination: URL) throws -> ImportReport {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { throw LedgerError(404, "No ledger found at \(source.path).") }
        guard !fm.fileExists(atPath: destination.path) else { throw LedgerError(409, "A ledger already exists at \(destination.path).") }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        let temp = destination.deletingLastPathComponent().appendingPathComponent(".import-\(UUID().uuidString).db")
        defer { for ext in ["", "-wal", "-shm"] { try? fm.removeItem(atPath: temp.path + ext) } }

        let src = try Database(path: source.path, readOnly: true)
        defer { src.close() }
        let report: ImportReport
        do {
            let dst = try Database(path: temp.path)
            defer { dst.close() }
            try src.backup(to: dst)
            try dst.exec("PRAGMA journal_mode = WAL;")
            guard try dst.get("PRAGMA integrity_check")?.string("integrity_check") == "ok" else {
                throw LedgerError(500, "The copied ledger failed its integrity check.")
            }
            report = try compare(source: src, copy: dst, sourcePath: source.path)
            guard report.ok else {
                throw LedgerError(500, "The copy does not match the web app's ledger for: \(report.mismatches.joined(separator: ", ")).")
            }
            // Record where this ledger came from (the web app ignores unknown settings).
            try dst.run("INSERT INTO settings (key, value) VALUES ('imported_from_web_app_at', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", isoNow())
            try dst.exec("PRAGMA wal_checkpoint(TRUNCATE);")
        }
        try fm.moveItem(at: temp, to: destination)
        return report
    }

    /// Compares two ledgers table by table and month by month.
    public static func compare(source: Database, copy: Database, sourcePath: String = "") throws -> ImportReport {
        func n(_ db: Database, _ t: String) throws -> Int { Int(try db.get("SELECT COUNT(*) AS n FROM \(t)")?.int("n") ?? 0) }
        let totalsSQL = """
            SELECT s.snapshot_date AS d, SUM(b.balance_cents) AS t, COUNT(*) AS c
            FROM balances b JOIN snapshots s ON s.id = b.snapshot_id GROUP BY s.snapshot_date ORDER BY s.snapshot_date
            """
        func totals(_ db: Database) throws -> [String: String] {
            Dictionary(uniqueKeysWithValues: try db.all(totalsSQL).map { ($0.string("d")!, "\($0.int("t")!)/\($0.int("c")!)") })
        }
        let a = try totals(source), b = try totals(copy)
        var mismatches = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted()
        for t in ["accounts", "snapshots", "balances", "audit_log"] where try n(source, t) != n(copy, t) {
            mismatches.append("table \(t)")
        }
        return ImportReport(source: sourcePath, months: try n(copy, "snapshots"), accounts: try n(copy, "accounts"),
                            balances: try n(copy, "balances"), auditEntries: try n(copy, "audit_log"), mismatches: mismatches)
    }
}
