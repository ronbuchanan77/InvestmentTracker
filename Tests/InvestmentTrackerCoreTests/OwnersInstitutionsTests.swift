// Version 2 (issue #2): owners, institutions and sign-ins are the user's own data.
import Foundation
import Testing
@testable import InvestmentTrackerCore

private func expectError(_ pattern: String, _ body: () throws -> Void) {
    do { try body(); Issue.record("expected an error matching \"\(pattern)\"") }
    catch { #expect(error.localizedDescription.contains(pattern), "\(error)") }
}

@Test func ownersAddRenameDeleteRules() throws {
    let L = try LedgerService(path: ":memory:")
    let a = try L.createOwner(name: "  Alex ", fullName: " ALEX  Q SMITH ")
    #expect(a.name == "Alex" && a.fullName == "ALEX Q SMITH" && a.accountCount == 0)
    let b = try L.createOwner(name: "Sam")
    #expect(b.fullName == nil)
    #expect(try L.listOwners().map(\.name) == ["Alex", "Sam"])
    expectError("already an owner called") { try L.createOwner(name: "alex") }
    expectError("Enter the owner's name") { try L.createOwner(name: "  ") }
    expectError("already an owner called") { try L.updateOwner(b.id, name: "ALEX") }
    #expect(try L.updateOwner(a.id, name: "alex").name == "alex") // own name, different case: fine
    #expect(try L.updateOwner(a.id, fullName: "").fullName == nil)
    expectError("can't be empty") { try L.updateOwner(a.id, name: " ") }

    // An owner with accounts can't be deleted; a rename shows on every account and in the series.
    let bank = try L.createInstitution(name: "Bank")
    let acct = try L.createAccount(NewAccount(institutionId: bank.id, ownerId: a.id, name: "TFSA"))
    try L.saveBalances("2026-11", [BalanceEntry(accountId: acct.id, cents: 500)])
    expectError("still owns 1 account") { try L.deleteOwner(a.id) }
    try L.updateOwner(a.id, name: "Alexandra")
    #expect(try L.listAccounts().first?.owner == "Alexandra")
    #expect(try L.buildSeries().first?.byOwner == ["Alexandra": 500])
    // Moving the account away frees the owner.
    try L.updateAccount(acct.id, AccountPatch(ownerId: b.id))
    try L.deleteOwner(a.id)
    #expect(try L.listOwners().map(\.name) == ["Sam"])
    expectError("no longer exists") { try L.deleteOwner(a.id) }
}

@Test func institutionsPortalURLsSignInsAndDeleteRules() throws {
    let L = try LedgerService(path: ":memory:")
    let ron = try L.createOwner(name: "Ron")
    let cash = try L.createInstitution(name: "Cash", portalURL: "  ")
    #expect(cash.portalURL == nil) // optional
    let bank = try L.createInstitution(name: "Big Bank", portalURL: "www.bigbank.com/sign in")
    #expect(bank.portalURL == "https://www.bigbank.com/signin")
    #expect(try L.createInstitution(name: "Other", portalURL: "http://example.org").portalURL == "http://example.org")
    expectError("portal's web address") { try L.createInstitution(name: "Bad", portalURL: "not a url") }
    expectError("already an institution called") { try L.createInstitution(name: "big bank") }
    expectError("Enter the institution's name") { try L.createInstitution(name: "") }
    #expect(try L.updateInstitution(bank.id, portalURL: "").portalURL == nil) // removing the portal
    try L.updateInstitution(bank.id, name: "Bigger Bank", portalURL: "bigbank.com")

    let s1 = try L.addSignIn(institutionId: bank.id, loginId: " AB 12 ", ownerId: ron.id)
    #expect(s1.loginId == "AB12" && s1.ownerName == "Ron")
    let s2 = try L.addSignIn(institutionId: bank.id)
    #expect(s2.loginId == nil && s2.ownerId == nil)
    try L.updateSignIn(s2.id, loginId: "XY", ownerId: nil)
    expectError("no longer exists") { try L.addSignIn(institutionId: bank.id, ownerId: 999) }
    var got = try L.listInstitutions().first { $0.id == bank.id }!
    #expect(got.name == "Bigger Bank" && got.signIns.map { $0.loginId ?? "" } == ["AB12", "XY"])

    // Deleting the sign-in's owner keeps the sign-in, without an owner.
    try L.deleteOwner(ron.id)
    got = try L.listInstitutions().first { $0.id == bank.id }!
    #expect(got.signIns.first?.ownerId == nil && got.signIns.count == 2)

    // An institution holding an account can't be deleted; an empty one goes with its sign-ins.
    let jo = try L.createOwner(name: "Jo")
    let a = try L.createAccount(NewAccount(institutionId: bank.id, ownerId: jo.id, name: "Chequing"))
    expectError("still holds 1 account") { try L.deleteInstitution(bank.id) }
    try L.updateAccount(a.id, AccountPatch(institutionId: cash.id))
    #expect(try L.listAccounts().first?.institution == "Cash")
    try L.deleteInstitution(bank.id)
    #expect(try L.db.get("SELECT COUNT(*) AS n FROM sign_ins")?.int("n") == 0)
    #expect(try L.listInstitutions().map(\.name) == ["Cash", "Other"])
}

@Test func accountEditsMatchTextAndInstitutionMoves() throws {
    let L = try seededLedger()
    var a = try L.updateAccount("SUNLIFE-RRSP", AccountPatch(matchText: "  "))
    #expect(a.matchText == nil && a.last4 == nil)
    a = try L.updateAccount("SUNLIFE-RRSP", AccountPatch(matchText: "acct 99887766"))
    #expect(a.matchText == "acct 99887766" && a.last4 == "7766")
    expectError("already uses") { try L.updateAccount("SUNLIFE-DCPP", AccountPatch(matchText: "ACCT-99887766")) }
    // Moving to another institution checks the match text there, and keeps it.
    try addAligned(L, id: "AL-1", number: "ACCT 99887766", owner: Fixture.ron)
    expectError("already uses") { try L.updateAccount("SUNLIFE-RRSP", AccountPatch(institutionId: Fixture.aligned)) }
    a = try L.updateAccount("SUNLIFE-NREG", AccountPatch(institutionId: Fixture.aligned, taxBucket: "Cash"))
    #expect(a.institution == "Aligned" && a.matchText == "(NREG)" && a.taxBucket == "Cash")
    expectError("Tax bucket cannot be empty") { try L.updateAccount("SUNLIFE-NREG", AccountPatch(taxBucket: " ")) }
    // A number that ends another account's number would find both, so it's refused either way round.
    func add(_ number: String, _ owner: Int64) throws {
        try L.createAccount(NewAccount(institutionId: Fixture.aligned, ownerId: owner, name: "Acct \(number)", matchText: number))
    }
    try add("1111111111", Fixture.ron)
    expectError("would also find") { try add("1111", Fixture.mel) }
    expectError("would also find") { try add("99-1111111111", Fixture.mel) }
    try add("2111", Fixture.mel)
    #expect(matchTextsClash("1111", "1111111111") && !matchTextsClash("2111", "1111111111"))
    #expect(!matchTextsClash("TFSA", "TFSA2") && matchTextsClash("TFSA", "TFSA"))
}

@Test func maskingAndMatchKeys() {
    #expect(maskedMatchText("1234567890") == "····7890")
    #expect(maskedMatchText("123-45") == "····2345")
    #expect(maskedMatchText("(DCPP)") == "(DCPP)")
    #expect(maskedMatchText("7890") == "7890")
    #expect(maskedMatchText("  ") == nil)
    #expect(matchKey("(dcpp)") == "DCPP")
    #expect(identifierMatches("DCPP", "(DCPP)"))
    #expect(!identifierMatches("DPSP", "(DCPP)"))
    #expect(identifierMatches("1234567890", "123-456-7890"))
    #expect(identifierMatches("1234567890", "7890"))     // last four digits
    #expect(!identifierMatches("1234567890", "890"))     // too short to be a suffix
    #expect(!identifierMatches("1234567890", "1234"))    // a prefix isn't a match
    #expect(!identifierMatches("RRSP", ""))
}

@Test func tunedReadersMatchAccountsByMatchText() throws {
    let L = try seededLedger()
    // The Sun Life plans are matched through their "(DCPP)"-style match texts, not their IDs.
    try L.updateAccount("SUNLIFE-DCPP", AccountPatch(name: "Pension"))
    let st = try L.evaluate("2026-11", parseSunLife(PagePayload(text: "Plan (DCPP) $5.00\nPlan (DPSP) $6.00\nTotal balance $11.00")),
                            institutionId: Fixture.sunLife)
    #expect(st.rows.map { $0.accountId ?? "-" } == ["SUNLIFE-DCPP", "SUNLIFE-DPSP"])
    #expect(st.rows[0].name == "Pension")
    // An account matched by its last four digits; an ambiguous match (two accounts) is left unrecognized.
    try addAligned(L, id: "AL-A", number: "4444", owner: Fixture.ron)
    try addAligned(L, id: "AL-B", number: "5555", owner: Fixture.mel)
    try addAligned(L, id: "AL-C", number: "9995555", owner: Fixture.mel)
    let page = PagePayload(rows: [["Account", "Market value"], ["RRSP 1111114444", "$10.00"], ["TFSA 9999995555", "$20.00"]])
    let al = try L.evaluate("2026-11", parseAligned(page, names: []), institutionId: Fixture.aligned)
    #expect(al.rows.map { $0.accountId ?? "-" } == ["AL-A", "-"])
}

// ---------- generic reader ----------

private let accts = [
    ReadableAccount(id: "A", name: "Chequing", owner: "Jo", matchText: "1234"),
    ReadableAccount(id: "B", name: "Savings", owner: "Jo", matchText: "****5678"),
    ReadableAccount(id: "C", name: "Brokerage", owner: "Jo", matchText: "Self-directed TFSA"),
]

@Test func genericReadsTableRowsByBalanceColumn() {
    let p = PagePayload(rows: [
        ["Account", "Book value", "Balance"],
        ["Chequing ••••1234", "$1.00", "$2,500.10"],
        ["Savings xxxx5678", "$9.00", "$10,000.00"],
        ["Self-directed  TFSA", "$5.00", "$7.25"],
    ])
    let r = parseGeneric(p, accounts: accts)
    #expect(r.rows.map { "\($0.accountId)=\($0.cents)" } == ["A=250010", "B=1000000", "C=725"])
    #expect(r.notFound == 0 && r.warnings.isEmpty && r.reader == .generic)
}

@Test func genericReadsTextLinesAndNeverTakesANumberFromAnAmount() {
    let text = """
        Accounts overview
        Total $99,999.99
        Chequing (1234)
        Available
        $2,500.10
        Savings 987-5678 $10,000.00
        You have $1,234.00 in pending deposits
        """
    let r = parseGeneric(PagePayload(text: text), accounts: accts)
    #expect(r.rows.map { "\($0.accountId)=\($0.cents)" } == ["A=250010", "B=1000000"])
    #expect(r.notFound == 1)
    #expect(r.warnings == ["Brokerage (Jo) was not found on the page."])
    // "$1,234.00" alone must not be read as account 1234.
    let only = parseGeneric(PagePayload(text: "You have $1,234.00 pending\nBalance $1,234.56"), accounts: [accts[0]])
    #expect(only.rows.isEmpty && only.notFound == 1)
}

@Test func genericStopsAtTheNextAccountOrATotal() {
    let text = "Chequing 1234\nSavings 5678\n$10.00\nSelf-directed TFSA\nTotal\n$50.00"
    let r = parseGeneric(PagePayload(text: text), accounts: accts)
    // Chequing has no amount before the Savings line; Savings takes $10; the TFSA stops at "Total".
    #expect(r.rows.map { "\($0.accountId)=\($0.cents)" } == ["B=1000"])
    #expect(r.notFound == 2)
}

@Test func genericFindsAFullNumberByItsLastDigitsAndSpacedNumbers() {
    let r = parseGeneric(PagePayload(text: "RRSP 5551231234 $40.00\nTFSA 12 34 56 78 $5.00"),
                         accounts: [accts[0], ReadableAccount(id: "D", name: "TFSA", owner: "Jo", matchText: "12345678")])
    #expect(r.rows.map { "\($0.accountId)=\($0.cents)" } == ["A=4000", "D=500"])
}

@Test func genericWithNoAccountsSaysSo() {
    let r = parseGeneric(PagePayload(text: "$5.00"), accounts: [])
    #expect(r.rows.isEmpty && r.warnings.count == 1)
}

@Test func genericCaptureStagesAgainstTheLedger() throws {
    let L = try LedgerService(path: ":memory:")
    let jo = try L.createOwner(name: "Jo")
    let bank = try L.createInstitution(name: "Bank", portalURL: "bank.example.com")
    let a = try L.createAccount(NewAccount(institutionId: bank.id, ownerId: jo.id, name: "Chequing", matchText: "1234"))
    let b = try L.createAccount(NewAccount(institutionId: bank.id, ownerId: jo.id, name: "Savings", matchText: "5678"))
    try L.saveBalances("2026-10", [BalanceEntry(accountId: a.id, cents: 100), BalanceEntry(accountId: b.id, cents: 100)])
    let parsed = parseGeneric(PagePayload(text: "Chequing 1234 $1.50"),
                              accounts: [a, b].map { ReadableAccount(id: $0.id, name: $0.name, owner: $0.owner, matchText: $0.matchText!) })
    let st = try L.evaluate("2026-11", parsed, institutionId: bank.id)
    #expect(st.rows.map { "\($0.accountId ?? "-")|\($0.status)|\($0.flags)" } == ["\(a.id)|new|[\"large-change\"]"])
    #expect(st.missing.map(\.name) == ["Savings"])
    try L.commitScrape("2026-11", [CapturedEntry(accountId: a.id, parsedCents: 150, cents: 150)])
    #expect(try L.getMonth("2026-11").rows.first { $0.id == a.id }?.source == "scrape")
}

@Test func sanitizerPlaceholderForAnyOwnerName() {
    #expect(namePlaceholder("Mary Jo") == "NAME_MARY_JO")
    let out = sanitize("Mary Jo Smith 12", names: [("Mary Jo", "MARY JO SMITH")])
    #expect(out == "NAME_MARY_JO 00")
}

@Test func version1BackupsAreRefused() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("v1-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let old = dir.appendingPathComponent("ledger_20261201.db")
    do {
        let db = try Database(path: old.path)
        try db.exec("""
            CREATE TABLE accounts (id TEXT PRIMARY KEY, institution TEXT NOT NULL, name TEXT NOT NULL, owner TEXT NOT NULL);
            CREATE TABLE snapshots (id INTEGER PRIMARY KEY); CREATE TABLE balances (id INTEGER PRIMARY KEY);
            INSERT INTO accounts VALUES ('X', 'Sun Life', 'x', 'Ron');
            """)
        db.close()
    }
    do { try Backup.validate(old); Issue.record("expected a refusal") }
    catch { #expect(error.localizedDescription.contains("earlier version")) }
}

@Test func earlyVersion2LedgerLosesItsAccountType() throws {
    // Ledgers made before the account type was dropped open fine, keep their accounts, and accept new ones.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("ledger-v2.db").path
    do {
        let L = try LedgerService(path: path)
        let o = try L.createOwner(name: "Alex"), i = try L.createInstitution(name: "Bank")
        try L.db.exec("ALTER TABLE accounts ADD COLUMN account_type TEXT NOT NULL DEFAULT 'Other';")
        try L.db.run("INSERT INTO accounts (id, institution_id, owner_id, name, account_type, tax_bucket) VALUES ('A', ?, ?, 'Old', 'RRSP', 'Registered')", i.id, o.id)
    }
    let L = try LedgerService(path: path)
    #expect(try L.db.all("PRAGMA table_info(accounts)").allSatisfy { $0.string("name") != "account_type" })
    #expect(try L.listAccounts().map(\.name) == ["Old"])
    try L.createAccount(NewAccount(institutionId: L.listInstitutions()[0].id, ownerId: L.listOwners()[0].id, name: "New"))
    #expect(try L.listAccounts().count == 2)
}
