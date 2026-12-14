import Foundation
import Testing
@testable import InvestmentTrackerCore

/// 5 December 2026, local time.
private let demoNow = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12))!

@Test func demoLedgerCoversTwentyYearsEndingLastMonth() throws {
    let L = try LedgerService(path: ":memory:")
    try DemoLedger.populate(L, now: demoNow)
    let series = try L.buildSeries()
    #expect(series.count == 240)
    #expect(series.first?.month == "2006-12")
    #expect(series.last?.month == "2026-11")
    #expect(try L.getMonth("2026-12").exists == false) // left for Enter balances
    #expect(try L.needsSetup() == false)
    #expect(try L.backupStatus(now: demoNow).reminder == false)

    // Three owners, four institutions (two with portals and sign-ins), several tax buckets, one closed account.
    #expect(try L.listOwners().map(\.name) == ["Alex", "Sam", "Joint"])
    let inst = try L.listInstitutions()
    #expect(inst.count == 4 && inst.filter { $0.portalURL != nil }.count == 2)
    #expect(inst.flatMap(\.signIns).count == 3)
    let accounts = try L.listAccounts()
    #expect(Set(accounts.map(\.taxBucket)).isSuperset(of: ["Registered", "Spousal RRSP", "TFSA", "Non-Registered"]))
    #expect(accounts.filter { !$0.active }.count == 1)
    #expect(accounts.contains { $0.alias != nil })

    // Every source shows up, plus adjusted balances and one incomplete month.
    let sources = Set(try L.db.all("SELECT DISTINCT source FROM balances").compactMap { $0.string("source") })
    #expect(sources == ["manual", "scrape", "adjustment"])
    #expect(series.contains { $0.accounts.contains(where: \.adjusted) })
    #expect(series.filter(\.incomplete).map(\.month) == ["2016-08"])
    #expect(try L.getAudit("2018-06", "DEMO-ALEX-DCPP").map(\.action) == ["create", "adjust"])
}

@Test func demoLedgerGrowsLikeTypicalCanadianSavings() throws {
    let L = try LedgerService(path: ":memory:")
    try DemoLedger.populate(L, now: demoNow)
    let series = try L.buildSeries()
    let total = series.last!.totalCents
    // A couple saving a typical few thousand dollars a year for twenty years: a few hundred thousand dollars.
    #expect(total > 200_000_00 && total < 600_000_00)
    // The market's history shows through: the 2008 crash, March 2020, 2022's slide, and the recoveries after.
    let at = Dictionary(uniqueKeysWithValues: series.map { ($0.month, $0.totalCents) })
    #expect(at["2009-02"]! < at["2008-08"]!)
    #expect(at["2009-12"]! > at["2009-02"]!)
    #expect(at["2020-03"]! < at["2020-01"]!)
    #expect(at["2020-12"]! > at["2020-01"]!)
    #expect(at["2022-09"]! < at["2021-12"]!)
    #expect(at["2024-12"]! > at["2022-09"]!)
    for y in 2006...2030 {
        let s = DemoLedger.yearlySavings(y) / 100
        #expect(s > 4_000 && s < 20_000)
    }
}

@Test func demoLedgerHasGoalsOfEveryKindAndAPlan() throws {
    let L = try LedgerService(path: ":memory:")
    try DemoLedger.populate(L, now: demoNow)
    let results = goalResults(try L.annualGoals(), series: try L.buildSeries())
    let statuses = Set(results.map(\.status))
    #expect(statuses.contains(.met) && statuses.contains(.missed) && statuses.contains(.upcoming))
    #expect(statuses.contains(.ahead) || statuses.contains(.behind))
    let plan = try L.savingsPlan()
    #expect(plan != .standard && !plan.years.isEmpty)
}

@Test func demoLedgerIsTheSameEveryTimeAndReplacesTheFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("ledger-v2.db").path
    let a = try DemoLedger.create(at: path, now: demoNow)
    try a.setSetting("scribble", "x")
    let totalA = try a.buildSeries().map(\.totalCents)
    a.db.close()
    let b = try DemoLedger.create(at: path, now: demoNow)
    #expect(try b.buildSeries().map(\.totalCents) == totalA)
    #expect(try b.getSettings()["scribble"] == nil)
}

@Test func demoDepositsAddUpToEachYearsSavings() {
    let accts = DemoLedger.demoAccounts()
    for year in 2007...2025 {
        let total = DemoLedger.depositPlan(year: year, accounts: accts, from: "2006-12", to: "2026-11").values.reduce(0, +)
        #expect(abs(total - DemoLedger.yearlySavings(year)) < 1)
    }
    // RRSP money goes in before the February deadline; TFSA money when new room opens in January.
    let plan = DemoLedger.depositPlan(year: 2015, accounts: accts, from: "2006-12", to: "2026-11")
    #expect(plan.keys.filter { $0.hasPrefix("DEMO-ALEX-RRSP@") } == ["DEMO-ALEX-RRSP@2015-02"])
    #expect(plan.keys.filter { $0.hasPrefix("DEMO-ALEX-TFSA@") } == ["DEMO-ALEX-TFSA@2015-01"])
}

@Test func demoMarketTablesLineUp() {
    #expect(DemoMarket.tsx.count == DemoMarket.sp500.count)
    #expect(DemoMarket.index("2025-09") == DemoMarket.tsx.count - 1)
}
