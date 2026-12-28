import Foundation
import Testing
@testable import InvestmentTrackerCore

private func seeded() throws -> LedgerService {
    let L = try seededLedger()
    try L.saveBalances("2026-11", [
        BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 100000),
        BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 5000),
    ])
    return L
}

@Test func planIgnoresUntouchedAndUnchangedCells() throws {
    let L = try seeded()
    let rows = try L.getMonth("2026-11").rows
    let plan = planLedgerEdits(rows: rows, drafts: ["SUNLIFE-RRSP": "$1,000.00", "SUNLIFE-DCPP": ""])
    #expect(plan.changes.isEmpty)
    #expect(plan.invalid.isEmpty)
    #expect(!plan.canSave)
    #expect(plan.totalCents == 105000)
    #expect(plan.recordedCount == 2)
}

@Test func planCollectsChangesNewBalancesAndZero() throws {
    let L = try seeded()
    let rows = try L.getMonth("2026-11").rows
    let plan = planLedgerEdits(rows: rows, drafts: [
        "SUNLIFE-RRSP": "$1,234.5", "CASH-FOR-INVESTING": "0", "SUNLIFE-DCPP": "$20",
    ])
    #expect(Set(plan.changes) == [
        BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 123450),
        BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 0),
        BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 2000),
    ])
    #expect(plan.canSave)
    #expect(plan.totalCents == 123450 + 0 + 2000)
    #expect(plan.recordedCount == 3)
}

@Test func planFlagsGarbageAndClearedRecordedBalances() throws {
    let L = try seeded()
    let rows = try L.getMonth("2026-11").rows
    let plan = planLedgerEdits(rows: rows, drafts: ["SUNLIFE-RRSP": "", "CASH-FOR-INVESTING": "abc", "SUNLIFE-DPSP": "$5"])
    #expect(plan.invalid == ["SUNLIFE-RRSP", "CASH-FOR-INVESTING"])
    #expect(!plan.canSave)
    #expect(plan.totalCents == 100000 + 5000 + 500) // invalid cells count at their recorded value
}

@Test func planNamesANegativeBalanceAndWillNotSaveIt() throws {
    let L = try seeded()
    let rows = try L.getMonth("2026-11").rows
    let plan = planLedgerEdits(rows: rows, drafts: ["SUNLIFE-RRSP": "-500", "CASH-FOR-INVESTING": "1.234,56"])
    #expect(plan.negative == ["SUNLIFE-RRSP"])
    #expect(plan.problem == "Balances can't be negative. Type 0 for an empty account.")
    #expect(plan.changes.isEmpty && !plan.canSave)
}

@Test func saveLedgerEditsAdjustsEntersAndAudits() throws {
    let L = try seeded()
    let n = try L.saveLedgerEdits("2026-11", [
        BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 110000),
        BalanceEntry(accountId: "CASH-FOR-INVESTING", cents: 5000), // unchanged: skipped
        BalanceEntry(accountId: "SUNLIFE-DCPP", cents: 0),
    ])
    #expect(n == 2)
    let rows = Dictionary(uniqueKeysWithValues: try L.getMonth("2026-11").rows.map { ($0.id, $0) })
    #expect(rows["SUNLIFE-RRSP"]?.balanceCents == 110000)
    #expect(rows["SUNLIFE-RRSP"]?.originalCents == 100000)
    #expect(rows["SUNLIFE-RRSP"]?.source == "adjustment")
    #expect(rows["SUNLIFE-DCPP"]?.balanceCents == 0)
    #expect(rows["SUNLIFE-DCPP"]?.source == "manual")
    #expect(rows["CASH-FOR-INVESTING"]?.source == "manual")
    #expect(try L.getAudit("2026-11", "SUNLIFE-RRSP").map(\.action) == ["create", "adjust"])
    #expect(try L.getAudit("2026-11", "SUNLIFE-DCPP").map(\.action) == ["create"])
}

@Test func saveLedgerEditsIsAllOrNothing() throws {
    let L = try seeded()
    #expect(throws: LedgerError.self) {
        try L.saveLedgerEdits("2026-11", [
            BalanceEntry(accountId: "SUNLIFE-RRSP", cents: 120000),
            BalanceEntry(accountId: "NOPE", cents: 1),
        ])
    }
    #expect(try L.getMonth("2026-11").rows.first { $0.id == "SUNLIFE-RRSP" }?.balanceCents == 100000)
    #expect(try L.getAudit("2026-11", "SUNLIFE-RRSP").map(\.action) == ["create"])
}
