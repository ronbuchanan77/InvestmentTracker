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
    let L = try seededLedger(path: dir.appendingPathComponent("ledger.db").path)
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
    let other = try seededLedger(path: dir.appendingPathComponent("incoming.db").path)
    try other.saveBalances("2025-01", [BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 500)])
    other.db.close()
    // The live ledger: one month at $9, with changes still in the WAL.
    let live = try seededLedger(path: livePath.path)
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

private func localDate(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

@Test func safetyCopiesAreLabelledWithTheDateTheyWereMade() {
    let dir = URL(fileURLWithPath: "/tmp")
    let f = dir.appendingPathComponent("pre-restore_20261228123405.db")
    #expect(Backup.safetyCopyLabel(f) == "Before restore, 28 Dec 2026, 12:34")
    #expect(Backup.safetyCopyLabel(dir.appendingPathComponent("pre-restore_20261228123405_2.db")) == "Before restore, 28 Dec 2026, 12:34")
    // A file the app didn't name keeps its own name.
    #expect(Backup.safetyCopyLabel(dir.appendingPathComponent("mine.db")) == "mine.db")
    #expect(Backup.safetyCopyDate(dir.appendingPathComponent("pre-restore_soon.db")) == nil)
}

@Test func summaryNamesTheBackupsDateLatestMonthAndAccountCount() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("pre-restore_20261228123405.db")
    let L = try seededLedger(path: file.path)
    try L.saveBalances("2026-10", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 1)])
    try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 2)])
    let count = try L.listAccounts().count
    L.db.close()
    let s = try Backup.summary(of: file)
    #expect(Backup.dateLabel(s.date) == "28 Dec 2026, 12:34")
    #expect(s.latestMonth == "2026-11")
    #expect(s.accountCount == count)

    // Any other backup is dated by the file.
    let other = dir.appendingPathComponent("ledger_copy.db")
    try FileManager.default.copyItem(at: file, to: other)
    try FileManager.default.setAttributes([.modificationDate: localDate(2025, 3, 4, 9, 5)], ofItemAtPath: other.path)
    #expect(try Backup.dateLabel(Backup.summary(of: other).date) == "4 Mar 2025, 09:05")
}

@Test func restoreMessageWarnsOnlyAboutUnsavedChangesThatExist() {
    let s = BackupSummary(date: localDate(2026, 12, 28, 12, 34), latestMonth: "2026-11", accountCount: 9)
    let clean = Backup.restoreMessage(s, unsavedChanges: false)
    #expect(clean.hasPrefix("Backup from 28 Dec 2026, 12:34. Latest month: Nov 2026. 9 accounts."))
    #expect(!clean.contains("unsaved"))
    #expect(Backup.restoreMessage(s, unsavedChanges: true).hasSuffix("Your unsaved changes will be discarded."))
    let empty = BackupSummary(date: s.date, latestMonth: nil, accountCount: 1)
    #expect(Backup.restoreMessage(empty, unsavedChanges: false).contains("Latest month: none. 1 account."))
}

@Test func aRestoreCanBeUndoneStraightAway() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let backups = dir.appendingPathComponent("backups")
    let other = try seededLedger(path: dir.appendingPathComponent("incoming.db").path)
    try other.saveBalances("2025-01", [BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 500)])
    other.db.close()
    var live = try seededLedger(path: dir.appendingPathComponent("ledger.db").path)
    try live.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 900)])

    // Several restores inside one second each keep their own safety copy.
    let first = try Backup.restore(from: dir.appendingPathComponent("incoming.db"), replacing: live, backupsDir: backups)
    let undo = try Backup.restore(from: first.safetyCopy, replacing: first.ledger, backupsDir: backups)
    #expect(try undo.ledger.buildSeries().map(\.totalCents) == [900])
    live = undo.ledger
    let again = try Backup.restore(from: undo.safetyCopy, replacing: live, backupsDir: backups)
    #expect(try again.ledger.buildSeries().map(\.totalCents) == [500])
    #expect(Backup.safetyCopies(in: backups).count == 3)
    #expect(Backup.safetyCopies(in: backups).first?.lastPathComponent == again.safetyCopy.lastPathComponent)
}

/// Restores a backup made by the web app into a throwaway Mac ledger. Runs only when INVESTMENT_TRACKER_RESTORE_SAMPLE names a
/// web app backup file (it is copied first, never opened in place).
@Test(.enabled(if: ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_RESTORE_SAMPLE"] != nil))
func restoresAWebAppBackup() throws {
    let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let sample = dir.appendingPathComponent("sample.db")
    try FileManager.default.copyItem(at: URL(fileURLWithPath: ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_RESTORE_SAMPLE"]!), to: sample)
    let live = try seededLedger(path: dir.appendingPathComponent("ledger.db").path)
    let r = try Backup.restore(from: sample, replacing: live, backupsDir: dir.appendingPathComponent("backups"))
    let s = try r.ledger.buildSeries()
    print("RESTORED web backup: \(s.count) months, latest \(s.last?.month ?? "-") \(Fmt.money(s.last?.totalCents))")
    let accounts = try r.ledger.listAccounts().count
    #expect(accounts > 0)
}
