import Foundation
import Testing
@testable import InvestmentTrackerCore

/// A ledger on disk (a safety copy needs one) with a right month, Nov, and a wrong one, Dec.
private struct Wrong {
    let dir: URL, backups: URL, L: LedgerService

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-delete-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        backups = dir.appendingPathComponent("backups")
        L = try seededLedger(path: dir.appendingPathComponent("ledger.db").path)
        try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100000)])
        try L.saveBalances("2026-12", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 999999),
                                       BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 5)])
    }

    func remove() { try? FileManager.default.removeItem(at: dir) }
}

@Test func deletingAWrongMonthReturnsToThePreviousTotal() throws {
    let w = try Wrong(); defer { w.remove() }
    #expect(try w.L.buildSeries().last?.totalCents == 1000004)
    _ = try Backup.deleteMonth("2026-12", from: w.L, backupsDir: w.backups)
    #expect(try w.L.buildSeries().map(\.month) == ["2026-11"])
    #expect(try w.L.buildSeries().last?.totalCents == 100000)
    #expect(try !w.L.getMonth("2026-12").exists)
    #expect(try w.L.getAudit("2026-12", "SUNLIFE-RRSP").map(\.action) == ["create", "delete"])
    #expect(try w.L.listAccounts().count == 6)
}

@Test func deletingAMonthSavesASafetyCopyOfItFirst() throws {
    let w = try Wrong(); defer { w.remove() }
    let copy = try Backup.deleteMonth("2026-12", from: w.L, backupsDir: w.backups)
    try Backup.validate(copy)
    #expect(try LedgerService(path: copy.path).buildSeries().map(\.totalCents) == [100000, 1000004])
    #expect(Backup.safetyCopies(in: w.backups).map(\.lastPathComponent) == [copy.lastPathComponent])
    // A second delete in the same second still gets its own copy.
    let again = try Backup.deleteMonth("2026-11", from: w.L, backupsDir: w.backups)
    #expect(again != copy)
    #expect(Backup.safetyCopies(in: w.backups).map(\.lastPathComponent) == [again, copy].map(\.lastPathComponent))
}

@Test func nothingIsDeletedWhenTheSafetyCopyCantBeSaved() throws {
    let w = try Wrong(); defer { w.remove() }
    try Data("in the way".utf8).write(to: w.backups) // a file where the folder should be
    #expect(throws: (any Error).self) { _ = try Backup.deleteMonth("2026-12", from: w.L, backupsDir: w.backups) }
    #expect(try w.L.buildSeries().map(\.totalCents) == [100000, 1000004])
}

@Test func deletingAMonthWithNothingRecordedIsRefused() throws {
    let w = try Wrong(); defer { w.remove() }
    #expect(throws: LedgerError.self) { _ = try Backup.deleteMonth("2025-01", from: w.L, backupsDir: w.backups) }
    #expect(Backup.safetyCopies(in: w.backups).isEmpty)
}

@Test func safetyCopiesListNewestFirstWhateverMadeThem() throws {
    let w = try Wrong(); defer { w.remove() }
    try FileManager.default.createDirectory(at: w.backups, withIntermediateDirectories: true)
    let names = ["pre-restore_20260101000000.db", "pre-delete_20260301000000.db", "pre-restore_20260201000000.db"]
    for n in names { try Data().write(to: w.backups.appendingPathComponent(n)) }
    #expect(Backup.safetyCopies(in: w.backups).map(\.lastPathComponent) == [names[1], names[2], names[0]])
}

@Test func onlyAnAccountWithNoBalancesCanBeDeleted() throws {
    let w = try Wrong(); defer { w.remove() }
    #expect(throws: LedgerError.self) { try w.L.deleteAccount("SUNLIFE-DCPP") }
    #expect(throws: LedgerError.self) { try w.L.deleteAccount("NOPE") }
    try w.L.deleteAccount("SUNLIFE-NREG")
    #expect(try !w.L.listAccounts().contains { $0.id == "SUNLIFE-NREG" })
    // Once its only month is gone, a mistaken account can go too.
    _ = try Backup.deleteMonth("2026-12", from: w.L, backupsDir: w.backups)
    try w.L.deleteAccount("SUNLIFE-DCPP")
    #expect(try w.L.listAccounts().count == 4)
}
