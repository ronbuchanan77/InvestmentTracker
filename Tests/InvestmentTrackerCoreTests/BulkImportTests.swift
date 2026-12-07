import Foundation
import Testing
@testable import InvestmentTrackerCore

private let rrsp = "Sun Life / Sun Life RRSP (Ron)"
private let cash = "Cash Pool / Cash for Investing (Joint)"

@Test func templateHasMonthThenOneColumnPerActiveAccountAndBlankMonthRows() throws {
    let L = try seededLedger()
    let csv = BulkImport.template(accounts: try L.listAccounts(), months: ["2026-01", "2026-02"])
    let rows = BulkImport.parseCSV(csv)
    #expect(rows.count == 3)
    #expect(rows[0].count == 7)
    #expect(rows[0][0] == "Month")
    #expect(rows[0].contains(rrsp))
    #expect(rows[1][0] == "2026-01")
    #expect(rows[1].dropFirst().allSatisfy { $0.isEmpty })
}

@Test func defaultMonthsAreTheTwelveBeforeCurrent() {
    let m = BulkImport.defaultMonths(before: "2026-03")
    #expect(m.first == "2025-03" && m.last == "2026-02" && m.count == 12)
}

@Test func csvParsingHandlesQuotesBomAndLineBreaks() {
    let rows = BulkImport.parseCSV("\u{FEFF}a,\"b, \"\"c\"\"\",d\r\n\r\n1, 2 ,\"\"\r\n3,4,5")
    #expect(rows == [["a", "b, \"c\"", "d"], ["1", "2", ""], ["3", "4", "5"]])
}

@Test func monthsAcceptCommonSpellings() {
    #expect(BulkImport.parseMonth("2021-03") == "2021-03")
    #expect(BulkImport.parseMonth("2021-03-31") == "2021-03")
    #expect(BulkImport.parseMonth("2021/3") == nil)
    #expect(BulkImport.parseMonth("Mar 2021") == "2021-03")
    #expect(BulkImport.parseMonth("September-2020") == "2020-09")
    #expect(BulkImport.parseMonth("soon") == nil)
}

@Test func importLoadsFilledCellsAndSkipsBlanks() throws {
    let L = try seededLedger()
    try L.saveBalances("2026-02", [BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100)])
    let csv = "Month,\"\(rrsp)\",\"\(cash)\"\n2026-01,\"$1,000.50\",\n2026-02,200.00,5\n"
    let plan = try L.planBulkImport(csv, current: "2026-06")
    #expect(plan.errors.isEmpty)
    #expect(plan.added == 2 && plan.changed == 1 && plan.unchanged == 0)
    #expect(try L.commitBulkImport(plan) == 3)
    let jan = try L.getMonth("2026-01").rows.first { $0.id == "SUNLIFE-RRSP" }
    #expect(jan?.balanceCents == 100050)
    #expect(try L.getMonth("2026-01").rows.first { $0.id == "CASH-FOR-INVESTING" }?.balanceCents == nil)
    #expect(try L.getMonth("2026-02").rows.first { $0.id == "SUNLIFE-RRSP" }?.balanceCents == 20000)
}

@Test func importSavesNothingWhenAnythingIsWrong() throws {
    let L = try seededLedger()
    let csv = "Month,\"\(rrsp)\",Nope\n2026-01,abc,1\n2026-01,5,\n2027-01,5,\nlater,5,\n"
    let plan = try L.planBulkImport(csv, current: "2026-06")
    #expect(!plan.canSave)
    #expect(plan.errors.count == 5)
    #expect(throws: LedgerError.self) { try L.commitBulkImport(plan) }
    #expect(try L.getMonth("2026-01").exists == false)
}

@Test func importRejectsFilesThatAreNotTemplatesOrAreEmpty() throws {
    let L = try seededLedger()
    #expect(try L.planBulkImport("Date,x\n1,2\n").errors.count == 1)
    #expect(try L.planBulkImport("Month,\"\(rrsp)\"\n2026-01,\n").errors == ["The file has no balances in it."])
}

@Test func importAcceptsAccountIdAsHeading() throws {
    let L = try seededLedger()
    let plan = try L.planBulkImport("Month,SUNLIFE-RRSP\n2026-01,10\n", current: "2026-06")
    #expect(plan.canSave && plan.added == 1)
}
