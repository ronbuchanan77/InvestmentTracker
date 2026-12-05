import Foundation
import Testing
@testable import InvestmentTrackerCore

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

@Test func copyLedgerCopiesEverythingAndLeavesSourceAlone() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("web.db"), dst = dir.appendingPathComponent("mac/ledger.db")
    do {
        let L = try LedgerService(path: src.path)
        try L.saveBalances("2026-10", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100000)])
        try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 120000)]) // left in the WAL
        let before = try Data(contentsOf: src)
        let r = try Importer.copyLedger(from: src, to: dst)
        #expect(r.ok)
        #expect(r.months == 2 && r.balances == 2 && r.accounts == 6)
        #expect(try Data(contentsOf: src) == before)
        L.db.close()
    }
    let copy = try LedgerService(path: dst.path)
    #expect(try copy.buildSeries().map(\.totalCents) == [100000, 120000])
    #expect(try copy.getSettings()["imported_from_web_app_at"] != nil)
    // Never overwrites an existing ledger.
    #expect(throws: LedgerError.self) { try Importer.copyLedger(from: src, to: dst) }
}

/// The web app closed: its WAL-mode ledger has no -wal / -shm beside it. A read-only copy must still work
/// and must not create those files.
@Test func copyLedgerWorksWhenTheWebAppIsClosed() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let src = dir.appendingPathComponent("web.db"), dst = dir.appendingPathComponent("mac/ledger.db")
    do {
        let L = try LedgerService(path: src.path)
        try L.saveBalances("2026-10", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100000)])
        L.db.close()
    }
    let fm = FileManager.default
    // Apple's SQLite keeps an empty -wal after closing; the web app's (Node's) removes both side files.
    for ext in ["-wal", "-shm"] { try? fm.removeItem(atPath: src.path + ext) }
    #expect(!fm.fileExists(atPath: src.path + "-wal") && !fm.fileExists(atPath: src.path + "-shm"))
    let before = try Data(contentsOf: src)
    let r = try Importer.copyLedger(from: src, to: dst)
    #expect(r.ok && r.months == 1)
    #expect(try Data(contentsOf: src) == before)
    #expect(!fm.fileExists(atPath: src.path + "-wal") && !fm.fileExists(atPath: src.path + "-shm"))
}

/// Parity check against the real web app. Runs only when both variables are set:
///   INVESTMENT_TRACKER_PARITY_SOURCE   = path to the web app's ledger.db (opened read-only)
///   INVESTMENT_TRACKER_PARITY_EXPECTED = JSON saved from the web app's GET /api/series
@Test(.enabled(if: ProcessInfo.processInfo.environment["INVESTMENT_TRACKER_PARITY_SOURCE"] != nil))
func seriesMatchesTheWebApp() throws {
    let env = ProcessInfo.processInfo.environment
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let dst = dir.appendingPathComponent("ledger.db")
    let report = try Importer.copyLedger(from: URL(fileURLWithPath: env["INVESTMENT_TRACKER_PARITY_SOURCE"]!), to: dst)
    #expect(report.ok)
    let mine = try LedgerService(path: dst.path).buildSeries()
    let web = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: env["INVESTMENT_TRACKER_PARITY_EXPECTED"]!))) as! [[String: Any]]
    #expect(mine.count == web.count)
    func cents(_ d: Any?) -> [String: Int64] {
        ((d as? [String: Any]) ?? [:]).mapValues { ($0 as! NSNumber).int64Value }
    }
    var diffs: [String] = []
    for (m, w) in zip(mine, web) {
        if m.month != w["month"] as? String { diffs.append("\(m.month): month order"); continue }
        if m.totalCents != (w["totalCents"] as! NSNumber).int64Value { diffs.append("\(m.month): total") }
        if m.momCents != (w["momCents"] as? NSNumber)?.int64Value { diffs.append("\(m.month): momCents") }
        if let p = (w["momPct"] as? NSNumber)?.doubleValue, abs((m.momPct ?? .nan) - p) > 1e-12 { diffs.append("\(m.month): momPct") }
        if m.byOwner != cents(w["byOwner"]) { diffs.append("\(m.month): byOwner") }
        if m.byBucket != cents(w["byBucket"]) { diffs.append("\(m.month): byBucket") }
        if m.byInstitution != cents(w["byInstitution"]) { diffs.append("\(m.month): byInstitution") }
        if m.missing != (w["missing"] as! [String]) { diffs.append("\(m.month): missing") }
        let wa = (w["accounts"] as! [[String: Any]]).map { "\($0["id"]!)=\($0["cents"]!)/\($0["name"]!)/\($0["adjusted"]!)" }
        let ma = m.accounts.map { "\($0.id)=\($0.cents)/\($0.name)/\($0.adjusted ? 1 : 0)" }
        if ma != wa { diffs.append("\(m.month): accounts") }
    }
    #expect(diffs.isEmpty, "\(diffs.prefix(20))")
    print("PARITY: \(mine.count) months compared, \(diffs.count) differences; \(report.balances) balances, \(report.auditEntries) audit rows")
}
