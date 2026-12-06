// Port of the web app's server/test/ledger.test.mjs. Same cases, same expected numbers.
import Foundation
import Testing
@testable import InvestmentTrackerCore

private func fresh() throws -> LedgerService { try seededLedger() }
private func count(_ L: LedgerService, _ table: String) throws -> Int64 {
    try L.db.get("SELECT COUNT(*) AS n FROM \(table)")!.int("n")!
}
private func expectError(_ pattern: String, _ body: () throws -> Void) {
    do { try body(); Issue.record("expected an error matching \"\(pattern)\"") }
    catch { #expect(error.localizedDescription.contains(pattern) || "\(error)".contains(pattern), "\(error)") }
}

@Test func monthHelpers() throws {
    #expect(try monthEnd("2026-02") == "2026-02-28")
    #expect(try monthEnd("2028-02") == "2028-02-29")
    #expect(try monthEnd("2026-12-05") == "2026-12-31")
    #expect(try monthEnd("2000-02") == "2000-02-29")
    #expect(try monthEnd("2100-02") == "2100-02-28")
    #expect(try prevMonth("2026-01") == "2025-12")
    expectError("Invalid month") { _ = try normMonth("2026-13") }
    expectError("Invalid month") { _ = try normMonth("26-01") }
}

@Test func aNewLedgerStartsEmptyAndReopensUnchanged() throws {
    let L = try LedgerService(path: ":memory:")
    #expect(try L.listAccounts().isEmpty && L.listOwners().isEmpty && L.listInstitutions().isEmpty)
    #expect(try L.needsSetup())
    try L.markSetupDone()
    #expect(try !L.needsSetup())
    #expect(try L.db.get("PRAGMA user_version")?.int("user_version") == SCHEMA_VERSION)
    let S = try fresh()
    try S.initSchema() // running the schema again changes nothing
    #expect(try S.listAccounts().count == 6)
}

@Test func aVersion1LedgerIsRefused() throws {
    let db = try Database(path: ":memory:")
    try db.exec("CREATE TABLE accounts (id TEXT PRIMARY KEY, institution TEXT, owner TEXT);")
    #expect(throws: LedgerError.self) { try LedgerService(db: db) }
}

@Test func savingTwiceNeverDuplicatesAndAuditsOverwrites() throws {
    let L = try fresh()
    try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100000)])
    let r = try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 105000)])
    #expect(r.saved == 1)
    #expect(try count(L, "balances") == 1)
    let audit = try L.getAudit("2026-11", "SUNLIFE-RRSP")
    #expect(audit.map(\.action) == ["create", "overwrite"])
    #expect(audit[1].oldCents == 100000)
}

// (The web app also rejects 12.5 cents; in Swift amounts are Int64, so fractional cents can't be passed at all.)
@Test func rejectsBadAmountsAndUnknownAccountsAndRollsBackTheBatch() throws {
    let L = try fresh()
    expectError("non-negative") { try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: -5)]) }
    expectError("Unknown account") {
        try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100), BalanceEntry(accountId: "NOPE", cents: 100)])
    }
    #expect(try count(L, "balances") == 0)
    #expect(try count(L, "snapshots") == 0)
}

@Test func adjustKeepsFirstOriginalDeleteLeavesAccount() throws {
    let L = try fresh()
    try L.saveBalances("2026-11", [BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 50000)])
    try L.adjustBalance("2026-11", "CASH-FOR-INVESTING", 60000)
    try L.adjustBalance("2026-11", "CASH-FOR-INVESTING", 70000)
    let m = try L.getMonth("2026-11").rows.first { $0.account.id == "CASH-FOR-INVESTING" }!
    #expect(m.balanceCents == 70000)
    #expect(m.originalCents == 50000)
    #expect(m.adjusted)
    try L.deleteBalance("2026-11", "CASH-FOR-INVESTING")
    #expect(try L.listAccounts().count == 6)
    #expect(try L.buildSeries().count == 0)
    expectError("No balance") { try L.deleteBalance("2026-11", "CASH-FOR-INVESTING") }
}

@Test func seriesTotalsSplitsMoMAndIncomplete() throws {
    let L = try fresh()
    try L.saveBalances("2026-10", [
        BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100000),
        BalanceEntry(accountId: "MANULIFE-MEL-RRSP", cents: 50000),
        BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 10000),
    ])
    try L.saveBalances("2026-11", [
        BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 110000),
        BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 10000),
    ]) // Manulife missing in Nov
    let s = try L.buildSeries()
    #expect(s.count == 2)
    #expect(s[0].totalCents == 160000)
    #expect(s[0].momCents == nil)
    #expect(s[0].byOwner == ["Ron": 100000, "Mel": 50000, "Joint": 10000])
    #expect(!s[0].incomplete)
    #expect(s[1].totalCents == 120000)
    #expect(s[1].momCents == -40000)
    #expect(abs(s[1].momPct! - -0.25) < 1e-9)
    #expect(s[1].incomplete)
    #expect(s[1].missing == ["MANULIFE-MEL-RRSP"])
    #expect(s[1].byInstitution["Sun Life"] == 110000)
}

@Test func quickFillPriorMonthValuesAreReturned() throws {
    let L = try fresh()
    try L.saveBalances("2026-10", [BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 123456)])
    let m = try L.getMonth("2026-11")
    #expect(!m.exists)
    #expect(m.rows.first { $0.account.id == "SUNLIFE-DCPP" }?.priorCents == 123456)
}

@Test func createAccountChecksOwnerInstitutionNameAndMatchText() throws {
    let L = try fresh()
    let a = try L.createAccount(NewAccount(institutionId: Fixture.aligned, ownerId: Fixture.ron, name: " Ron  TFSA ",
                                           matchText: "123-456-7890", accountType: "TFSA", taxBucket: "TFSA"))
    #expect(a.name == "Ron TFSA" && a.owner == "Ron" && a.institution == "Aligned")
    #expect(a.last4 == "7890" && a.matchText == "123-456-7890")
    #expect(UUID(uuidString: a.id) != nil)
    // The same number at the same institution is refused, however it's punctuated.
    expectError("already uses") {
        try L.createAccount(NewAccount(institutionId: Fixture.aligned, ownerId: Fixture.mel, name: "x", matchText: "1234567890"))
    }
    // ...but is fine at another institution.
    try L.createAccount(NewAccount(institutionId: Fixture.manulife, ownerId: Fixture.mel, name: "x", matchText: "1234567890"))
    expectError("already has an account called") {
        try L.createAccount(NewAccount(institutionId: Fixture.aligned, ownerId: Fixture.ron, name: "ron tfsa"))
    }
    expectError("no longer exists") { try L.createAccount(NewAccount(institutionId: Fixture.aligned, ownerId: 99, name: "x")) }
    expectError("no longer exists") { try L.createAccount(NewAccount(institutionId: 99, ownerId: Fixture.ron, name: "x")) }
    expectError("Enter the account's name") { try L.createAccount(NewAccount(institutionId: Fixture.aligned, ownerId: Fixture.ron, name: "  ")) }
    // Defaults when type and bucket are left empty; a label match text has no last four digits.
    let c = try L.createAccount(NewAccount(institutionId: Fixture.cashPool, ownerId: Fixture.joint, name: "Emergency fund", matchText: "(DCPP)"))
    #expect(c.accountType == "Other" && c.taxBucket == "Unassigned" && c.last4 == nil)
}

@Test func inactiveAccountsStayInHistoryButAreNotExpected() throws {
    let L = try fresh()
    try L.saveBalances("2026-10", [BalanceEntry(accountId: "SUNLIFE-NREG", cents: 1000), BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 1000)])
    try L.updateAccount("SUNLIFE-NREG", AccountPatch(active: false))
    try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 1000)])
    let s = try L.buildSeries()
    #expect(s[0].totalCents == 2000)
    #expect(!s[1].incomplete)
}

@Test func backupReminderAfter30Days() throws {
    let L = try fresh()
    #expect(try !L.backupStatus().reminder)
    try L.setSetting("last_backup_at", isoNow(Date(timeIntervalSinceNow: -31 * 86400)))
    #expect(try L.backupStatus().reminder)
}

@Test func saveMonthTypedAndCapturedSaveAndRollBackTogether() throws {
    let L = try fresh()
    let r = try L.saveMonth("2026-11",
        manual: [BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 100000)],
        captured: [CapturedEntry(accountId: "SUNLIFE-DCPP", parsedCents: 500, cents: 500),
                   CapturedEntry(accountId: "SUNLIFE-RRSP", parsedCents: 700, cents: 750)])
    #expect(r.saved == 3)
    let by = Dictionary(uniqueKeysWithValues: try L.getMonth("2026-11").rows.map { ($0.account.id, $0) })
    #expect(by["CASH-FOR-INVESTING"]?.source == "manual")
    #expect(by["SUNLIFE-DCPP"]?.source == "scrape")
    #expect(by["SUNLIFE-RRSP"]?.source == "adjustment")
    #expect(by["SUNLIFE-RRSP"]?.originalCents == 700)
    // Stored values stay as they are; only the display labels are past tense (#6).
    #expect(by["SUNLIFE-DCPP"]?.source.map(sourceLabel) == "Scraped")
    #expect(sourceLabel("manual") == "Manual")
    #expect(sourceLabel("adjustment") == "Adjusted")
    #expect(sourceLabel("unknown") == "unknown")
    // A bad captured item undoes the typed one too.
    expectError("Unknown account") {
        try L.saveMonth("2026-12", manual: [BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 1)],
                        captured: [CapturedEntry(accountId: "NOPE", parsedCents: 1, cents: 1)])
    }
    #expect(try !L.getMonth("2026-12").exists)
}

@Test func updateAccountFieldsAndAliasClearing() throws {
    let L = try fresh()
    var a = try L.updateAccount("SUNLIFE-RRSP", AccountPatch(alias: "Ron group RRSP", taxBucket: "Registered", sortOrder: 5))
    #expect(a.displayName == "Ron group RRSP")
    #expect(a.sortOrder == 5)
    a = try L.updateAccount("SUNLIFE-RRSP", AccountPatch(alias: "  "))
    #expect(a.alias == nil)
    expectError("Name cannot be empty") { try L.updateAccount("SUNLIFE-RRSP", AccountPatch(name: " ")) }
    expectError("Unknown account") { try L.updateAccount("NOPE", AccountPatch(name: "x")) }
}

@Test func saveSettingsValidatesLikeTheWebApp() throws {
    let L = try fresh()
    #expect(try L.captureConfig().toleranceCents == 5)
    // Holder names come from the owners' names on statements, in owner order; owners without one are left out.
    #expect(try L.captureConfig().names.map { "\($0.owner)=\($0.name)" } == ["Ron=RONALD BUCHANAN", "Mel=MELANIE BUCHANAN"])
    try L.saveSettings(toleranceCents: 25)
    #expect(try L.captureConfig().toleranceCents == 25)
    expectError("between 0 and 100000") { try L.saveSettings(toleranceCents: -1) }
    #expect(try L.captureConfig().toleranceCents == 25) // nothing saved from the rejected call
}

@Test func moveAccountDropsBeforeTargetWithinActiveGroup() throws {
    let L = try fresh()
    let ids = { try L.listAccounts().map(\.id) }
    let start = try ids()
    #expect(start.prefix(2) == ["SUNLIFE-DCPP", "SUNLIFE-DPSP"])
    try L.moveAccount("SUNLIFE-DPSP", before: "SUNLIFE-DCPP")
    #expect(try ids().prefix(2) == ["SUNLIFE-DPSP", "SUNLIFE-DCPP"])
    try L.moveAccount("SUNLIFE-DPSP", before: "SUNLIFE-DPSP") // onto itself: no change
    #expect(try ids().first == "SUNLIFE-DPSP")
    // Dragging the first account several rows down lands it just above the target.
    try L.moveAccount("SUNLIFE-DPSP", before: start[3])
    #expect(try ids().prefix(3) == ["SUNLIFE-DCPP", start[2], "SUNLIFE-DPSP"])
    // nil drops at the very end.
    try L.moveAccount("SUNLIFE-DCPP", before: nil)
    #expect(try ids().last == "SUNLIFE-DCPP")
    // The order is saved as distinct sort orders.
    #expect(Set(try L.listAccounts().map(\.sortOrder)).count == start.count)
    // An active account dropped among inactive ones stays at the bottom of the active group.
    try L.updateAccount("CASH-FOR-INVESTING", AccountPatch(active: false))
    try L.moveAccount("MANULIFE-MEL-RRSP", before: nil)
    #expect(try ids().suffix(2) == ["MANULIFE-MEL-RRSP", "CASH-FOR-INVESTING"])
    expectError("Unknown account") { try L.moveAccount("NOPE", before: nil) }
}
