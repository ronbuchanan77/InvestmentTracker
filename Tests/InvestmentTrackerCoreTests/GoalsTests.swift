import Foundation
import Testing
@testable import InvestmentTrackerCore

private func pt(_ month: String, _ total: Int64) -> SeriesPoint {
    SeriesPoint(month: month, totalCents: total, momCents: nil, momPct: nil, byOwner: [:], byBucket: [:], byInstitution: [:],
                accounts: [], missing: [], incomplete: false)
}

@Test func goalsAreAddedEditedAndDeleted() throws {
    let l = try LedgerService(path: ":memory:")
    #expect(try l.annualGoals().isEmpty)
    try l.saveGoal(year: 2027, cents: 200_000_00)
    try l.saveGoal(year: 2025, cents: 100_000_00)
    #expect(try l.annualGoals() == [AnnualGoal(year: 2025, cents: 100_000_00), AnnualGoal(year: 2027, cents: 200_000_00)])

    // Edit the amount, then move a goal to another year.
    try l.saveGoal(year: 2025, cents: 120_000_00, replacing: 2025)
    try l.saveGoal(year: 2026, cents: 150_000_00, replacing: 2025)
    #expect(try l.annualGoals().map(\.year) == [2026, 2027])
    #expect(try l.annualGoals()[0].cents == 150_000_00)

    // A year can't be taken twice, and bad input is refused.
    #expect(throws: LedgerError.self) { try l.saveGoal(year: 2027, cents: 1) }
    #expect(throws: LedgerError.self) { try l.saveGoal(year: 2026, cents: 1, replacing: 2027) }
    #expect(throws: LedgerError.self) { try l.saveGoal(year: 2030, cents: 0) }
    #expect(throws: LedgerError.self) { try l.saveGoal(year: 99, cents: 1) }

    try l.deleteGoal(year: 2026)
    #expect(try l.annualGoals().map(\.year) == [2027])
    #expect(throws: LedgerError.self) { try l.deleteGoal(year: 2026) }
}

@Test func goalLineStartsFromThePreviousYearEnd() {
    let series = [pt("2025-11", 90_000), pt("2025-12", 100_000), pt("2026-06", 130_000)]
    let goals = [AnnualGoal(year: 2026, cents: 160_000), AnnualGoal(year: 2027, cents: 200_000)]
    let path = goalPath(goals, series: series)
    #expect(path == [GoalPoint(month: "2025-12", cents: 100_000, isGoal: false),
                     GoalPoint(month: "2026-12", cents: 160_000, isGoal: true),
                     GoalPoint(month: "2027-12", cents: 200_000, isGoal: true)])
    #expect(goalValue(path, at: "2026-06") == 130_000) // halfway through the year
    #expect(goalValue(path, at: "2025-06") == nil)
    #expect(goalValue(path, at: "2028-01") == nil)

    // Cut to a window: the ends are interpolated, the goals inside are kept.
    let cut = goalPath(path, from: "2026-06", to: "2027-06")
    #expect(cut == [GoalPoint(month: "2026-06", cents: 130_000, isGoal: false),
                    GoalPoint(month: "2026-12", cents: 160_000, isGoal: true),
                    GoalPoint(month: "2027-06", cents: 180_000, isGoal: false)])
}

@Test func goalResultsPerYear() {
    let series = [pt("2024-12", 100), pt("2025-12", 180), pt("2026-06", 260)]
    let goals = [2024, 2025, 2026, 2027].map { AnnualGoal(year: $0, cents: [2024: 90, 2025: 200, 2026: 400, 2027: 500][$0]!) }
    let r = Dictionary(uniqueKeysWithValues: goalResults(goals, series: series).map { ($0.goal.year, $0) })
    #expect(r[2024]?.status == .met)
    #expect(r[2025]?.status == .missed)
    #expect(r[2025]?.differenceCents == -20)
    // 2026 is under way: the goal line runs 200 → 400, so June's target is 300.
    #expect(r[2026]?.status == .behind)
    #expect(r[2026]?.targetCents == 300)
    #expect(r[2027]?.status == .upcoming)
    #expect(goalResults(goals, series: series).map(\.goal.year) == [2027, 2026, 2025, 2024])
}
