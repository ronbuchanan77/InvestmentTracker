import Foundation
import Testing
@testable import InvestmentTrackerCore

private func pt(_ month: String, _ total: Int64, incomplete: Bool = false) -> SeriesPoint {
    SeriesPoint(month: month, totalCents: total, momCents: nil, momPct: nil, byOwner: [:], byBucket: [:], byInstitution: [:],
                accounts: [], missing: incomplete ? ["X"] : [], incomplete: incomplete)
}

/// `count` months ending at 2026-12, growing `monthly` per month from `start` cents.
private func growing(_ count: Int, from start: Double, monthly: Double) -> [SeriesPoint] {
    (0..<count).map { i in pt(Fmt.addMonths("2026-12", i - count + 1), Int64((start * pow(1 + monthly, Double(i))).rounded())) }
}

@Test func trendRecoversASteadyGrowthRate() throws {
    let s = growing(36, from: 100_000_000, monthly: 0.01)
    let p = try #require(buildProjection(s))
    #expect(p.months.count == 61)
    #expect(p.months.first == "2026-12")
    #expect(p.months.last == "2031-12")
    #expect(p.trendCents.first == s.last!.totalCents)
    #expect(abs(p.trendAnnualRate - (pow(1.01, 12) - 1)) < 1e-6)
    let expected = Double(s.last!.totalCents) * pow(1.01, 60)
    #expect(abs(Double(p.finalTrend) - expected) / expected < 1e-6)
    #expect(p.basisMonths == 36)
}

@Test func trendUsesOnlyTheLastThreeYears() throws {
    // Flat for 4 years, then 1% a month for the last 3: the old flat years must not drag the rate down.
    let flat = (0..<48).map { pt(Fmt.addMonths("2020-01", $0), 50_000_000) }
    let recent = growing(36, from: 50_000_000, monthly: 0.01)
    let p = try #require(buildProjection(flat + recent))
    #expect(abs(p.trendAnnualRate - (pow(1.01, 12) - 1)) < 1e-6)
}

@Test func incompleteMonthsAreLeftOutOfTheTrend() throws {
    var s = growing(24, from: 100_000_000, monthly: 0.005)
    let m = s[10]
    s[10] = pt(m.month, m.totalCents / 2, incomplete: true)
    let p = try #require(buildProjection(s))
    #expect(abs(p.trendAnnualRate - (pow(1.005, 12) - 1)) < 1e-6)
}

@Test func planAddsDepositsAndCompoundsTheReturn() throws {
    let s = [pt("2026-11", 9_000_000), pt("2026-12", 10_000_000)] // $100,000
    let p = try #require(buildProjection(s))
    let r = pow(1.05, 1.0 / 12) - 1, d = 5_000_000.0 / 12
    // After one year: the starting balance grows exactly 5%, plus a year of monthly deposits and their growth.
    let year1 = 10_000_000 * 1.05 + d * (pow(1 + r, 12) - 1) / r
    #expect(abs(Double(p.planCents[12]) - year1) < 1)
    #expect(p.planCents[0] == 10_000_000)
    // Without deposits it is plain 5% a year.
    var none = SavingsPlan.standard
    none.standardYearlyCents = 0
    let q = try #require(buildProjection(s, plan: none))
    #expect(abs(Double(q.finalPlan) - 10_000_000 * pow(1.05, 5)) < 1)
}

@Test func planYearsReplaceTheStandardAndAddLumpSums() throws {
    let s = [pt("2026-11", 9_000_000), pt("2026-12", 10_000_000)]
    // No growth, so the plan is just the starting balance plus deposits.
    let plan = SavingsPlan(yearlyReturn: 0, standardYearlyCents: 1_200_000,
                           years: [PlanYear(year: 2028, regularCents: 0, lumpCents: 5_000_000, lumpMonth: 6),
                                   PlanYear(year: 2029, regularCents: 2_400_000, lumpCents: -1_000_000, lumpMonth: 3)],
                           horizonYears: 4)
    let p = try #require(buildProjection(s, plan: plan))
    #expect(p.months.last == "2030-12")
    let at = { (m: String) in p.planCents[p.months.firstIndex(of: m)!] }
    #expect(at("2027-12") == 11_200_000)            // standard $12,000
    #expect(at("2028-05") == 11_200_000)            // 2028 saves nothing monthly…
    #expect(at("2028-06") == 16_200_000)            // …but adds $50,000 in June
    #expect(at("2029-03") == 16_200_000 + 600_000 - 1_000_000) // $24,000 a year, less $10,000 taken out in March
    #expect(at("2030-12") == 16_200_000 + 2_400_000 - 1_000_000 + 1_200_000)
}

@Test func planIsSavedAndValidated() throws {
    let l = try LedgerService(path: ":memory:")
    #expect(try l.savingsPlan() == .standard)
    let plan = SavingsPlan(yearlyReturn: 0.065, standardYearlyCents: 6_000_000,
                           years: [PlanYear(year: 2030, regularCents: 0, lumpCents: 20_000_000, lumpMonth: 9)], horizonYears: 10)
    try l.saveAllSettings(goals: [AnnualGoal(year: 2030, cents: 300_000_000)], plan: plan,
                          toleranceCents: 5, holderRon: "R", holderMel: "M")
    #expect(try l.savingsPlan() == plan)
    #expect(try l.annualGoals() == [AnnualGoal(year: 2030, cents: 300_000_000)])

    // A bad part saves nothing at all.
    var bad = plan
    bad.yearlyReturn = 2
    #expect(throws: LedgerError.self) {
        try l.saveAllSettings(goals: [], plan: bad, toleranceCents: 5, holderRon: "R", holderMel: "M")
    }
    #expect(try l.annualGoals().count == 1)
    #expect(try l.savingsPlan() == plan)
}

@Test func crossoverIsTheMonthTheLeaderChanges() throws {
    // Shrinking history: the trend falls, so the plan leads from the start and they never cross.
    let falling = try #require(buildProjection(growing(12, from: 100_000_000, monthly: -0.01)))
    #expect(falling.crossover == nil)
    #expect(falling.finalPlan > falling.finalTrend)
    // Fast growth on a small balance: deposits lead early, then the trend overtakes.
    let fast = try #require(buildProjection(growing(36, from: 1_000_000, monthly: 0.04)))
    let c = try #require(fast.crossover)
    let k = fast.months.firstIndex(of: c)!
    #expect(fast.trendCents[k] > fast.planCents[k])
    #expect(fast.trendCents[k - 1] <= fast.planCents[k - 1])
}

@Test func projectionNeedsTwoMonths() {
    #expect(buildProjection([]) == nil)
    #expect(buildProjection([pt("2026-12", 100)]) == nil)
}
