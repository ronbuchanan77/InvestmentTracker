import Foundation
import Testing
@testable import InvestmentTrackerCore

// ----- Move Up / Move Down -----

/// Moves an account one step the way the Accounts page does, among the accounts shown, and returns the new order.
private func step(_ L: LedgerService, _ id: String, up: Bool, showing: Set<String>? = nil) throws -> [String] {
    let all = try L.listAccounts()
    let shown = all.filter { showing?.contains($0.id) ?? true }
    let move = try #require(accountMove(id, up: up, shown: shown, all: all))
    try L.moveAccount(id, before: move.before)
    return try L.listAccounts().map(\.id)
}

private let dcpp = "SUNLIFE-DCPP", dpsp = "SUNLIFE-DPSP", rrsp = "SUNLIFE-RRSP", nreg = "SUNLIFE-NREG",
            lee = "MANULIFE-LEE-RRSP", cash = "CASH-FOR-INVESTING"

@Test func moveUpAndMoveDownSwapWithTheNeighbour() throws {
    let L = try seededLedger()
    #expect(try step(L, rrsp, up: true) == [dcpp, rrsp, dpsp, nreg, lee, cash])
    #expect(try step(L, rrsp, up: false) == [dcpp, dpsp, rrsp, nreg, lee, cash])
    #expect(try step(L, lee, up: false) == [dcpp, dpsp, rrsp, nreg, cash, lee]) // to the very end
}

@Test func thereIsNoMovePastEitherEndOfTheActiveOrInactiveGroup() throws {
    let L = try seededLedger()
    try L.updateAccount(cash, AccountPatch(active: false))
    let all = try L.listAccounts()
    #expect(accountMove(dcpp, up: true, shown: all, all: all) == nil)
    #expect(accountMove(lee, up: false, shown: all, all: all) == nil) // the inactive one below isn't a neighbour
    #expect(accountMove(cash, up: true, shown: all, all: all) == nil)
    #expect(accountMove(cash, up: false, shown: all, all: all) == nil)
    #expect(accountMove("NOBODY", up: true, shown: all, all: all) == nil)
}

@Test func inASearchedListAMoveStepsPastTheNextAccountShown() throws {
    let L = try seededLedger()
    let showing: Set = [dcpp, nreg, cash]
    #expect(try step(L, nreg, up: true, showing: showing) == [nreg, dcpp, dpsp, rrsp, lee, cash])
    #expect(try step(L, nreg, up: false, showing: showing) == [dcpp, nreg, dpsp, rrsp, lee, cash])
}

// ----- chart values -----

private func series() throws -> [SeriesPoint] {
    let L = try seededLedger()
    try L.saveBalances("2026-10", [BalanceEntry(accountId: dcpp, cents: 100_000), BalanceEntry(accountId: lee, cents: 100_000)])
    try L.saveBalances("2026-11", [BalanceEntry(accountId: dcpp, cents: 150_000), BalanceEntry(accountId: lee, cents: 100_000)])
    try L.saveBalances("2026-12", [BalanceEntry(accountId: dcpp, cents: 150_000)])
    return try L.buildSeries()
}

@Test func aChartPointIsSpokenWithItsValueChangeAndGoal() throws {
    let s = try series()
    #expect(spokenChartValue(s[0]).hasPrefix("Net worth $2,000.00"))
    #expect(!spokenChartValue(s[0]).contains("last month"))
    #expect(spokenChartValue(s[1], goalCents: 300_000)
        .hasPrefix("Net worth $2,500.00, up $500.00 (25.00%) from last month, goal line $3,000.00, behind by $500.00"))
    #expect(spokenChartValue(s[1], goalCents: 200_000).contains("goal line $2,000.00, ahead by $500.00"))
    let last = spokenChartValue(s[2])
    #expect(last.contains("down $1,000.00 (40.00%) from last month"))
    #expect(last.hasSuffix("incomplete: 1 account missing"))
}

@Test func anOwnersAreaIsSpokenWithItsShareOfNetWorth() throws {
    let s = try series()
    #expect(spokenChartValue(s[1], series: "Pat", in: .owner) == "Pat $1,500.00, 60.0% of net worth $2,500.00")
}
