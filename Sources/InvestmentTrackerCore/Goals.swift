// Annual goals for the total balance: storage, the goal line drawn on charts, and how each year did.
// Goals live in the settings table as JSON (key "annual_goals"), so the schema stays identical to the web app's
// (which ignores unknown settings) and goals travel with every backup.
import Foundation

/// A target for the total balance at the end of a calendar year (the December snapshot).
public struct AnnualGoal: Identifiable, Hashable, Codable, Sendable {
    public let year: Int
    public let cents: Int64
    public var id: Int { year }
    /// The month the goal applies to: December of its year.
    public var month: String { String(format: "%04d-12", year) }
    public init(year: Int, cents: Int64) { self.year = year; self.cents = cents }
}

let GOALS_KEY = "annual_goals"
public let GOAL_YEARS = 1900...2200

extension LedgerService {
    /// All annual goals, oldest year first.
    public func annualGoals() throws -> [AnnualGoal] {
        guard let raw = try getSettings()[GOALS_KEY], !raw.isEmpty else { return [] }
        let goals = (try? JSONDecoder().decode([AnnualGoal].self, from: Data(raw.utf8))) ?? []
        return goals.sorted { $0.year < $1.year }
    }

    /// Adds a goal, or changes one. `replacing` is the year being edited (which may move to a new `year`).
    public func saveGoal(year: Int, cents: Int64, replacing old: Int? = nil) throws {
        guard GOAL_YEARS.contains(year) else { throw LedgerError(400, "Enter a year between \(GOAL_YEARS.lowerBound) and \(GOAL_YEARS.upperBound).") }
        guard cents > 0, cents <= 10_000_000_000_000 else { throw LedgerError(400, "Enter a goal above $0.") }
        try db.tx {
            var goals = try annualGoals()
            if year != old, goals.contains(where: { $0.year == year }) {
                throw LedgerError(409, "There is already a goal for \(year). Edit that one instead.")
            }
            goals.removeAll { $0.year == year || $0.year == old }
            goals.append(AnnualGoal(year: year, cents: cents))
            try writeGoals(goals)
        }
    }

    public func deleteGoal(year: Int) throws {
        try db.tx {
            var goals = try annualGoals()
            guard goals.contains(where: { $0.year == year }) else { throw LedgerError(404, "There is no goal for \(year).") }
            goals.removeAll { $0.year == year }
            try writeGoals(goals)
        }
    }

    private func writeGoals(_ goals: [AnnualGoal]) throws {
        let data = try JSONEncoder().encode(goals.sorted { $0.year < $1.year })
        try setSetting(GOALS_KEY, String(decoding: data, as: UTF8.self))
    }
}

// ---------- the goal line ----------

/// A corner of the goal line. `isGoal` is false where the line starts from an actual balance or is cut at the
/// edge of the chart.
public struct GoalPoint: Hashable, Sendable {
    public let month: String
    public let cents: Int64
    public let isGoal: Bool
    public init(month: String, cents: Int64, isGoal: Bool) { self.month = month; self.cents = cents; self.isGoal = isGoal }
}

/// The goal line: straight segments joining each year-end goal. A goal whose previous year has no goal starts from
/// the actual balance at the end of that previous year, so each year reads as "the steady path from where we were
/// to where we wanted to be". With no such balance it simply joins the previous goal, if any.
public func goalPath(_ goals: [AnnualGoal], series: [SeriesPoint]) -> [GoalPoint] {
    let years = Set(goals.map(\.year))
    var points: [GoalPoint] = []
    for g in goals.sorted(by: { $0.year < $1.year }) {
        if !years.contains(g.year - 1),
           let start = series.last(where: { $0.month.hasPrefix("\(g.year - 1)-") }) {
            points.append(GoalPoint(month: start.month, cents: start.totalCents, isGoal: false))
        }
        points.append(GoalPoint(month: g.month, cents: g.cents, isGoal: true))
    }
    return points
}

/// The goal line's value at `month`, or nil outside the line.
public func goalValue(_ path: [GoalPoint], at month: String) -> Int64? {
    let x = monthIdx(month)
    guard let first = path.first, let last = path.last, x >= monthIdx(first.month), x <= monthIdx(last.month) else { return nil }
    for (a, b) in zip(path, path.dropFirst()) where x <= monthIdx(b.month) {
        let xa = monthIdx(a.month), xb = monthIdx(b.month)
        if xb == xa { return b.cents }
        let t = Double(x - xa) / Double(xb - xa)
        return Int64((Double(a.cents) + t * Double(b.cents - a.cents)).rounded())
    }
    return first.cents // a one-point line
}

/// The part of the goal line between `from` and `to` (inclusive), with the ends cut exactly at the edges.
public func goalPath(_ path: [GoalPoint], from: String, to: String) -> [GoalPoint] {
    let lo = monthIdx(from), hi = monthIdx(to)
    guard lo <= hi else { return [] }
    var out = path.filter { (lo...hi).contains(monthIdx($0.month)) }
    if let v = goalValue(path, at: from), out.first?.month != from { out.insert(GoalPoint(month: from, cents: v, isGoal: false), at: 0) }
    if let v = goalValue(path, at: to), out.last?.month != to { out.append(GoalPoint(month: to, cents: v, isGoal: false)) }
    return out
}

// ---------- how each year did ----------

public struct GoalResult: Identifiable, Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        /// The year is over (it has a December snapshot, or a later month exists).
        case met, missed
        /// The year is under way: compared with where the goal line is at the latest month.
        case ahead, behind
        /// Nothing recorded for the year yet.
        case upcoming
    }
    public let goal: AnnualGoal
    public var id: Int { goal.year }
    /// The year's last snapshot, if any.
    public let actualMonth: String?
    public let actualCents: Int64?
    /// What the result is measured against: the goal itself for a finished year, the goal line for one under way.
    public let targetCents: Int64?
    public let status: Status
    /// Actual minus target.
    public var differenceCents: Int64? { actualCents.flatMap { a in targetCents.map { a - $0 } } }
    /// Share of the year-end goal reached.
    public var fractionOfGoal: Double? { actualCents.map { Double($0) / Double(goal.cents) } }
}

/// Each goal with the actual balance for its year, newest year first.
public func goalResults(_ goals: [AnnualGoal], series: [SeriesPoint]) -> [GoalResult] {
    let path = goalPath(goals, series: series)
    let lastMonth = series.last?.month
    return goals.sorted { $0.year > $1.year }.map { g in
        guard let actual = series.last(where: { $0.month.hasPrefix("\(g.year)-") }) else {
            return GoalResult(goal: g, actualMonth: nil, actualCents: nil, targetCents: nil, status: .upcoming)
        }
        let finished = actual.month == g.month || (lastMonth.map { $0 > g.month } ?? false)
        if finished {
            return GoalResult(goal: g, actualMonth: actual.month, actualCents: actual.totalCents, targetCents: g.cents,
                              status: actual.totalCents >= g.cents ? .met : .missed)
        }
        let target = goalValue(path, at: actual.month) ?? g.cents
        return GoalResult(goal: g, actualMonth: actual.month, actualCents: actual.totalCents, targetCents: target,
                          status: actual.totalCents >= target ? .ahead : .behind)
    }
}

private func monthIdx(_ m: String) -> Int {
    let p = m.split(separator: "-").compactMap { Int($0) }
    return p.count >= 2 ? p[0] * 12 + p[1] - 1 : 0
}
