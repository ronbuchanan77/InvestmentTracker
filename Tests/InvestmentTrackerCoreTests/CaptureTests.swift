// Port of the web app's server/test/capture.test.mjs. Same fixtures, same expected values.
import Foundation
import Testing
@testable import InvestmentTrackerCore

private let NAMES: HolderNames = [("Pat", "PATRICK TREMBLAY"), ("Lee", "LESLIE TREMBLAY")]
private func fresh() throws -> LedgerService { try seededLedger() }

private let sunLifeTable = PagePayload(url: "https://www.sunnet.sunlife.com/x", title: "My Sun Life", rows: [
    ["Plan", "Contributions", "Balance"],
    ["Deferred Profit Sharing Plan (DPSP)", "$1.00", "$20,000.50"],
    ["Defined Contribution Pension Plan (DCPP)", "$2.00", "$100,000.25"],
    ["Group RRSP (RRSP)", "$3.00", "$50,000.00"],
    ["Non-registered (NREG)", "$4.00", "$9,999.25"],
    ["Total balance", "", "$180,000.00"],
])
private let sunLifeText = PagePayload(
    text: "Your plans\nDCPP\n$100,000.25\nDPSP $20,000.50\nRRSP $50,000.00\nNREG $9,999.25\nTotal balance\n$180,000.00\n")
private let alignedTable = PagePayload(url: "https://clientportal.aligned.digital/accounts", title: "Aligned", rows: [
    ["Account", "Type", "Number", "Market value"],
    ["PATRICK TREMBLAY"],
    ["Pat RRSP", "RRSP", "1111111111", "$300,000.10"],
    ["Pat TFSA", "TFSA", "2222222222", "$80,000.00"],
    ["LESLIE TREMBLAY"],
    ["Lee Spousal RRSP", "Spousal RRSP", "3333333333", "$60,000.00"],
    ["Lee LIRA", "LIRA", "4444444444", "$10,000.00"],
    ["Kids RESP", "RESP", "5555555555", "$12,000.00"],
    ["Joint Cash", "Cash Non-Registered", "6666666666", "$1,234.56"],
    ["Total", "", "", "$451,234.66"],
])

private func pairs(_ r: ParseResult) -> [String: Int64] { Dictionary(uniqueKeysWithValues: r.rows.map { ($0.key, $0.cents) }) }

@Test func amountParsingIsCentsExact() {
    #expect(parseAmounts("$1,234.56 / ($7.05)").map(\.cents) == [123456, -705])
    #expect(parseAmounts("no money 1234567890").isEmpty)
    #expect(parseAmounts("−$12.00").map(\.cents) == [-1200])
}

@Test func sunLifeTableUsesBalanceColumnAndPassesChecksum() {
    let r = parseSunLife(sunLifeTable)
    #expect(r.rows.map { "\($0.key)=\($0.cents)" } == ["SUNLIFE-DCPP=10000025", "SUNLIFE-DPSP=2000050", "SUNLIFE-RRSP=5000000", "SUNLIFE-NREG=999925"])
    #expect(r.checksum?.ok == true)
    #expect(r.informationalTotalCents == 18000000)
    // No owner is assumed (it comes from the matched account); each row is identified by its plan code.
    #expect(r.rows.allSatisfy { $0.owner == nil })
    #expect(r.rows.map { $0.match ?? "" } == ["DCPP", "DPSP", "RRSP", "NREG"])
}

@Test func sunLifeTextFallbackAndWrongTotalFailsChecksum() {
    let r = parseSunLife(sunLifeText)
    #expect(r.rows.count == 4)
    #expect(r.checksum?.ok == true)
    let bad = parseSunLife(PagePayload(text: sunLifeText.text.replacingOccurrences(of: "$180,000.00", with: "$181,000.00")))
    #expect(bad.checksum?.ok == false)
    #expect(bad.checksum?.diffCents == -100000)
    #expect(bad.warnings.contains { $0.contains("do not add up") })
}

@Test func sunLifeToleranceAdjustableAndMissingPlansWarn() {
    let off = PagePayload(text: sunLifeText.text.replacingOccurrences(of: "$180,000.00", with: "$180,000.04"))
    #expect(parseSunLife(off, toleranceCents: 5).checksum?.ok == true)
    #expect(parseSunLife(off, toleranceCents: 1).checksum?.ok == false)
    let partial = parseSunLife(PagePayload(text: "DCPP $1.00\nTotal balance $1.00"))
    #expect(partial.rows.count == 1)
    #expect(partial.warnings.filter { $0.contains("not found") }.count == 3)
}

@Test func alignedOwnersFromHeadingsRespSkippedTypesAndTotal() {
    let r = parseAligned(alignedTable, names: NAMES)
    #expect(r.rows.count == 5)
    #expect(r.skippedResp == 1)
    let by = Dictionary(uniqueKeysWithValues: r.rows.map { ($0.number!, $0) })
    #expect(by["1111111111"]?.cents == 30000010)
    #expect(by["1111111111"]?.owner == "Pat")
    #expect(by["3333333333"]?.owner == "Lee")
    #expect(by["3333333333"]?.type == "Spousal RRSP")
    #expect(by["4444444444"]?.type == "LIRA")
    #expect(by["6666666666"]?.type == "Cash Non-Registered")
    #expect(r.informationalTotalCents == 45123466)
    #expect(by["6666666666"]?.owner == "Lee") // inherits the heading above it (editable in staging)
    #expect(r.warnings.isEmpty)
}

@Test func alignedRowHolderWinsUnknownFlaggedNoDoubleCount() {
    let r = parseAligned(PagePayload(rows: [
        ["STRANGER", "RRSP", "7777777777", "$5.00"],
        ["LESLIE TREMBLAY", "TFSA", "8888888888", "$6.00"],
        ["LESLIE TREMBLAY", "TFSA", "8888888888", "$6.00"],
    ]), names: NAMES)
    #expect(r.rows.count == 2)
    #expect(r.rows.first { $0.number == "7777777777" }?.owner == nil)
    #expect(r.rows.first { $0.number == "8888888888" }?.owner == "Lee")
}

@Test func alignedTextOnlyFallback() {
    let r = parseAligned(PagePayload(text: "PATRICK TREMBLAY\nRRSP\n1111111111\n$10.00\nTFSA\n2222222222\n$20.00\n"), names: NAMES)
    #expect(r.rows.map { "\($0.number!)=\($0.cents)=\($0.owner ?? "-")" } == ["1111111111=1000=Pat", "2222222222=2000=Pat"])
}

@Test func alignedDashboardLayoutKeepsOwnHolderAndBalance() {
    let text = [
        "ACCOUNT VALUES", "ACCOUNT NAME", "MARKET VALUE (CAD)",
        "PATRICK TREMBLAY", "RRSP - 1000000001", "$800,000.00",
        "PATRICK TREMBLAY", "TFSA - 1000000002", "$40,000.00",
        "LESLIE TREMBLAY", "TFSA - 1000000003", "$30,000.00",
        "PATRICK TREMBLAY", "Cash (Non-Registered) - 1000000004", "$20,000.00",
        "PATRICK TREMBLAY", "LIRA - 1000000005", "$10,000.00",
        "MARKET VALUE", "$900,000.00", "*Cash balances are recorded as of the last business day.",
    ].joined(separator: "\n")
    let r = parseAligned(PagePayload(text: text), names: NAMES)
    #expect(r.rows.map { "\($0.last4!)|\($0.type ?? "-")|\($0.owner ?? "-")|\($0.cents)" } == [
        "0001|RRSP|Pat|80000000", "0002|TFSA|Pat|4000000", "0003|TFSA|Lee|3000000",
        "0004|Cash Non-Registered|Pat|2000000", "0005|LIRA|Pat|1000000",
    ])
    #expect(r.informationalTotalCents == 90000000)
    #expect(r.warnings.isEmpty)
    let bad = parseAligned(PagePayload(text: text.replacingOccurrences(of: "$10,000.00", with: "$11,000.00")), names: NAMES)
    #expect(bad.warnings.contains { $0.contains("add up to $901,000.00 but the page total is $900,000.00") })
}

@Test func readerDetection() {
    #expect(detectReader("https://www.sunnet.sunlife.com/a") == .sunlife)
    #expect(detectReader("https://clientportal.aligned.digital/") == .aligned)
    #expect(detectReader("https://example.com") == nil)
    #expect(PortalReader.forURL("https://example.com/login") == .generic)
    #expect(PortalReader.forURL(nil) == .generic)
    #expect(PortalReader.forURL("https://www.sunnet.sunlife.com/signin") == .sunlife)
}

@Test func sanitizerLeavesOnlyZerosAndRedactsNames() {
    let out = sanitize("PATRICK TREMBLAY 1111111111 $300,000.10 leslie  tremblay", names: NAMES)
    let body = out.components(separatedBy: "\n").dropFirst(2).joined(separator: "\n") // after the title and "Generated:" date
    #expect(body.range(of: "[1-9]", options: .regularExpression) == nil)
    #expect(out.range(of: "tremblay|patrick|leslie", options: [.regularExpression, .caseInsensitive]) == nil)
    #expect(out.contains("NAME_PAT") && out.contains("NAME_LEE"))
}

@Test func stagingStatusesUnrecognizedMissingLargeChange() throws {
    let L = try fresh()
    try L.saveBalances("2026-10", [
        BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 10000025), BalanceEntry(accountId: "SUNLIFE-DPSP", cents: 1000000),
        BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 5000000), BalanceEntry(accountId: "SUNLIFE-NREG", cents: 999925)])
    try L.saveBalances("2026-11", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 5000000), BalanceEntry(accountId: "SUNLIFE-NREG", cents: 1)])
    var noNreg = sunLifeTable; noNreg.rows = sunLifeTable.rows.filter { !$0[0].contains("NREG") }
    let st = try L.evaluate("2026-11", parseSunLife(noNreg), institutionId: Fixture.sunLife)
    let by = Dictionary(uniqueKeysWithValues: st.rows.map { ($0.key, $0) })
    #expect(by["SUNLIFE-RRSP"]?.status == "unchanged")
    #expect(by["SUNLIFE-DCPP"]?.status == "new")
    #expect(by["SUNLIFE-DPSP"]?.flags.contains("large-change") == true) // 10,000 → 20,000.50 vs prior month
    #expect(st.missing.map(\.accountId) == ["SUNLIFE-NREG"])
    #expect(st.checksum?.ok == false)

    let al = try L.evaluate("2026-11", parseAligned(alignedTable, names: NAMES), institutionId: Fixture.aligned)
    #expect(al.rows.allSatisfy { !$0.registered && $0.accountId == nil })
    #expect(al.rows[0].suggest?.matchText == "1111111111")
    #expect(al.rows[0].suggest?.institutionId == Fixture.aligned)
    #expect(al.rows[0].suggest?.taxBucket == "Registered")
    try addAligned(L, id: "ALIGNED-1111111111", number: "1111111111", owner: Fixture.pat, name: "Pat RRSP")
    let al2 = try L.evaluate("2026-11", parseAligned(alignedTable, names: NAMES), institutionId: Fixture.aligned)
    #expect(al2.rows[0].registered)
    #expect(al2.rows[0].accountId == "ALIGNED-1111111111")
    // A Sun Life page captured on the Aligned sign-in finds nothing to match there.
    #expect(try L.evaluate("2026-11", parseSunLife(sunLifeTable), institutionId: Fixture.aligned).rows.allSatisfy { !$0.registered })
}

@Test func stagingRonsSignInDoesNotListMelsUnseenAccountsAsMissing() throws {
    let L = try fresh()
    let accts = [("ALIGNED-1000000001", "0001", Fixture.pat), ("ALIGNED-1000000009", "0009", Fixture.lee), ("ALIGNED-1000000008", "0008", Fixture.pat), ("ALIGNED-1000000007", "0007", Fixture.joint)]
    for (id, l4, owner) in accts { try addAligned(L, id: id, number: "100000" + l4, owner: owner) }
    try L.saveBalances("2026-10", accts.map { BalanceEntry(accountId: $0.0, cents: 100) })
    let parsed = parseAligned(PagePayload(text: ["PATRICK TREMBLAY", "RRSP - 1000000001", "$800,000.00"].joined(separator: "\n")), names: NAMES)
    // Pat and Lee have sign-ins of their own at Aligned; Joint doesn't, so Joint's accounts count for either sign-in.
    func missing(_ owner: String?) throws -> [String] { try L.evaluate("2026-11", parsed, institutionId: Fixture.aligned, owner: owner).missing.map(\.accountId).sorted() }
    #expect(try missing("Pat") == ["ALIGNED-1000000007", "ALIGNED-1000000008"])
    #expect(try missing(nil) == ["ALIGNED-1000000007", "ALIGNED-1000000008", "ALIGNED-1000000009"])
}

@Test func commitScrapeAtomicIdempotentEditedKeepsOriginal() throws {
    let L = try fresh()
    let items = [CapturedEntry(accountId: "SUNLIFE-DCPP", parsedCents: 1000, cents: 1000),
                 CapturedEntry(accountId: "SUNLIFE-RRSP", parsedCents: 2000, cents: 2500)]
    let a = try L.commitScrape("2026-11", items)
    #expect(a.created == 2 && a.updated == 0 && a.unchanged == 0)
    let b = try L.commitScrape("2026-11", items)
    #expect(b.created == 0 && b.updated == 0 && b.unchanged == 2)
    #expect(try L.db.get("SELECT COUNT(*) AS n FROM balances")!.int("n") == 2)
    let row = try L.getMonth("2026-11").rows.first { $0.account.id == "SUNLIFE-RRSP" }!
    #expect(row.balanceCents == 2500 && row.originalCents == 2000 && row.adjusted)
    try L.commitScrape("2026-11", [CapturedEntry(accountId: "SUNLIFE-RRSP", parsedCents: 3000, cents: 3000)])
    #expect(try L.getMonth("2026-11").rows.first { $0.account.id == "SUNLIFE-RRSP" }!.adjusted == false)
    #expect(throws: LedgerError.self) {
        try L.commitScrape("2026-12", [CapturedEntry(accountId: "SUNLIFE-DCPP", parsedCents: 1, cents: 1), CapturedEntry(accountId: "NOPE", parsedCents: 1, cents: 1)])
    }
    #expect(try L.buildSeries().count == 1)
}

@Test func captureConfigDefaultsAndOverrides() throws {
    let L = try fresh()
    #expect(try L.captureConfig().toleranceCents == 5)
    #expect(try L.captureConfig().names.first?.name == "PATRICK TREMBLAY")
    try L.setSetting("checksum_tolerance_cents", "0")
    #expect(try L.captureConfig().toleranceCents == 0)
}

// ---- regression: the real Sun Life page layout (returns "9.40%" sit between the plan name and the balance) ----
private let sunLifeReal = """
$206,723.27
Workplace investments
Ribbon Communications Canada ULC Retirement Plan
Account/Plan #: 27225E000853 - 01
Manage plan
Defined Contribution Pension Plan (DCPP)
9.40%
(5 years)
$54,130.59
Deferred Profit Sharing Plan (DPSP)
11.00%
(5 years)
$34,264.43
Registered Retirement Savings Plan (RRSP)
7.80%
(5 years)
$108,235.84
Non-Registered Savings Plan (NREG)
19.20%
(2 years)
$10,092.41
Total balance
$206,723.27
Learn more
Explore what your plan has to offer
"""
private let expectedReal: [String: Int64] = ["SUNLIFE-DCPP": 5413059, "SUNLIFE-DPSP": 3426443, "SUNLIFE-RRSP": 10823584, "SUNLIFE-NREG": 1009241]

@Test func sunLifeRealLayoutTextLines() {
    let r = parseSunLife(PagePayload(text: sunLifeReal))
    #expect(pairs(r) == expectedReal)
    #expect(r.checksum?.ok == true)
    #expect(r.informationalTotalCents == 20672327)
    #expect(r.warnings.isEmpty)
}

@Test func sunLifeRealLayoutCellShapedAndOneLineRows() {
    let r = parseSunLife(PagePayload(rows: [
        ["Defined Contribution Pension Plan (DCPP)"], ["9.40% (5 years)", "$54,130.59"],
        ["Deferred Profit Sharing Plan (DPSP) 11.00% (5 years) $34,264.43"],
        ["Registered Retirement Savings Plan (RRSP)", "7.80% (5 years)", "$108,235.84"],
        ["Non-Registered Savings Plan (NREG)", "19.20% (2 years)", "$10,092.41"],
        ["Total balance", "$206,723.27"],
    ]))
    #expect(pairs(r) == expectedReal)
    #expect(r.checksum?.ok == true)
}

@Test func percentagesNeverMoneyAndStrayRrspDoesNotStealBalance() {
    #expect(parseAmounts("11.00% (5 years) 9.40%").isEmpty)
    #expect(parseAmounts("9.40% $54,130.59").map(\.cents) == [5413059])
    let r = parseSunLife(PagePayload(text: "Contribution room RRSP\nSee details\n" + sunLifeReal))
    #expect(r.rows.first { $0.key == "SUNLIFE-RRSP" }?.cents == 10823584)
}

@Test func diagnosticsReportIsSanitized() {
    let p = PagePayload(url: "https://clientportal.aligned.digital/accounts/1111111111", title: "x",
                        text: "PATRICK TREMBLAY RRSP - 1111111111 $300,000.10\nSigned in as TREMBLAYP000", rows: [["LESLIE TREMBLAY", "$5.00"]])
    let out = diagnosticsReport(log: ["2026-12-04T10:00:00Z opened"], payload: p, parsed: parseAligned(p, names: NAMES),
                                names: NAMES, accessIds: ["TREMBLAYP000"])
    let body = out.components(separatedBy: "\n").dropFirst(2).joined(separator: "\n") // after the title and "Generated:" date
    #expect(body.range(of: "[1-9]", options: .regularExpression) == nil)
    #expect(out.range(of: "tremblay|patrick|leslie", options: [.regularExpression, .caseInsensitive]) == nil)
    #expect(out.contains("ACCESS_ID"))
    #expect(out.contains("== Visible text =="))
}
