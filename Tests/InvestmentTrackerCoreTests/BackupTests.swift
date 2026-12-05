import Foundation
import Testing
@testable import InvestmentTrackerCore

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-backup-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

@Test func backupWritesARestorableCopyAndRecordsTheDate() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let L = try LedgerService(path: dir.appendingPathComponent("ledger.db").path)
    try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 123)])
    #expect(try L.backupStatus().lastBackupAt == nil)
    let out = dir.appendingPathComponent(Backup.suggestedName())
    try Backup.backUp(L, to: out)
    try Backup.backUp(L, to: out) // replacing an existing file works too
    try Backup.validate(out)
    #expect(try LedgerService(path: out.path).buildSeries().map(\.totalCents) == [123])
    #expect(try L.backupStatus().lastBackupAt != nil)
    #expect(try !L.backupStatus().reminder)
    #expect(Backup.suggestedName().hasPrefix("ledger_2") && Backup.suggestedName().count == "ledger_20261204.db".count)
}

@Test func validateRejectsWhatTheWebAppRejects() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let tiny = dir.appendingPathComponent("tiny.db"); try Data("hi".utf8).write(to: tiny)
    #expect(throws: LedgerError(400, "No database file received.")) { try Backup.validate(tiny) }
    let text = dir.appendingPathComponent("notes.db"); try Data(repeating: 65, count: 500).write(to: text)
    #expect(throws: LedgerError(400, "That file is not a SQLite database.")) { try Backup.validate(text) }
    let other = dir.appendingPathComponent("other.db")
    do { let db = try Database(path: other.path); try db.exec("CREATE TABLE accounts (id TEXT); CREATE TABLE snapshots (id INT);"); db.close() }
    #expect(throws: LedgerError(400, "This does not look like a ledger backup (missing table \"balances\").")) { try Backup.validate(other) }
}

@Test func restoreSwapsTheLedgerAndKeepsASafetyCopy() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let livePath = dir.appendingPathComponent("ledger.db")
    let backups = dir.appendingPathComponent("backups")
    // The backup to restore: one month at $5.
    let other = try LedgerService(path: dir.appendingPathComponent("incoming.db").path)
    try other.saveBalances("2025-01", [BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 500)])
    other.db.close()
    // The live ledger: one month at $9, with changes still in the WAL.
    let live = try LedgerService(path: livePath.path)
    try live.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 900)])

    let r = try Backup.restore(from: dir.appendingPathComponent("incoming.db"), replacing: live, backupsDir: backups)
    #expect(try r.ledger.buildSeries().map(\.month) == ["2025-01"])
    #expect(try LedgerService(path: r.safetyCopy.path).buildSeries().map(\.totalCents) == [900])
    #expect(Backup.safetyCopies(in: backups).map(\.lastPathComponent) == [r.safetyCopy.lastPathComponent])
    // A bad file is refused before anything is touched.
    let junk = dir.appendingPathComponent("junk.db"); try Data(repeating: 0, count: 500).write(to: junk)
    #expect(throws: LedgerError.self) { _ = try Backup.restore(from: junk, replacing: r.ledger, backupsDir: backups) }
    #expect(try r.ledger.buildSeries().map(\.month) == ["2025-01"])
}

/// Restores a backup made by the web app into a throwaway Mac ledger. Runs only when INVESTMENT_TRACKER_RESTORE_SAMPLE names a
/// web app backup file (it is copied first, never opened in place).
@Test(.enabled(if: ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_RESTORE_SAMPLE"] != nil))
func restoresAWebAppBackup() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let sample = dir.appendingPathComponent("sample.db")
    try FileManager.default.copyItem(at: URL(fileURLWithPath: ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_RESTORE_SAMPLE"]!), to: sample)
    let live = try LedgerService(path: dir.appendingPathComponent("ledger.db").path)
    let r = try Backup.restore(from: sample, replacing: live, backupsDir: dir.appendingPathComponent("backups"))
    let s = try r.ledger.buildSeries()
    print("RESTORED web backup: \(s.count) months, latest \(s.last?.month ?? "-") \(Fmt.money(s.last?.totalCents))")
    let accounts = try r.ledger.listAccounts().count
    #expect(accounts > 0)
}
