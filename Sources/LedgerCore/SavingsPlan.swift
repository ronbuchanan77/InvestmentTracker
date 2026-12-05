// The savings plan behind the Projection tab's plan line: a yearly return, standard yearly savings, and year-by-year
// changes with optional lump sums. Stored in the settings table as JSON (key "savings_plan"), like annual goals.
import Foundation

/// One year that differs from the standard plan.
public struct PlanYear: Identifiable, Hashable, Codable, Sendable {
    public let year: Int
    /// Saved over the year in equal monthly parts. Replaces the standard yearly savings for this year.
    public let regularCents: Int64
    /// A one-off amount added (or, if negative, taken out) in `lumpMonth`.
    public let lumpCents: Int64
    /// 1–12; the month the lump sum lands in.
    public let lumpMonth: Int
    public var id: Int { year }
    public var totalCents: Int64 { regularCents + lumpCents }
    public init(year: Int, regularCents: Int64, lumpCents: Int64 = 0, lumpMonth: Int = 1) {
        self.year = year; self.regularCents = regularCents; self.lumpCents = lumpCents; self.lumpMonth = lumpMonth
    }
}

public struct SavingsPlan: Hashable, Codable, Sendable {
    /// Yearly return, compounded monthly (0.05 = 5% a year).
    public var yearlyReturn: Double
    /// Saved every year that has no entry in `years`, in equal monthly parts.
    public var standardYearlyCents: Int64
    /// Years that differ from the standard, oldest first.
    public var years: [PlanYear]
    /// How far ahead the Projection tab looks.
    public var horizonYears: Int

    public static let standard = SavingsPlan(yearlyReturn: 0.05, standardYearlyCents: 5_000_000, years: [], horizonYears: 5)
    public static let returnRange = -0.5...0.5
    public static let horizonRange = 1...30
    public static let maxCents: Int64 = 10_000_000_000_000

    public init(yearlyReturn: Double, standardYearlyCents: Int64, years: [PlanYear], horizonYears: Int) {
        self.yearlyReturn = yearlyReturn; self.standardYearlyCents = standardYearlyCents
        self.years = years.sorted { $0.year < $1.year }; self.horizonYears = horizonYears
    }

    /// What the plan adds in `month` ("YYYY-MM").
    public func deposit(in month: String) -> Double {
        let p = month.split(separator: "-").compactMap { Int($0) }
        guard p.count == 2 else { return 0 }
        guard let y = years.first(where: { $0.year == p[0] }) else { return Double(standardYearlyCents) / 12 }
        return Double(y.regularCents) / 12 + (y.lumpMonth == p[1] ? Double(y.lumpCents) : 0)
    }

    /// Throws a message fit for the user if anything is out of range.
    public func validate() throws {
        guard Self.returnRange.contains(yearlyReturn), yearlyReturn.isFinite else {
            throw LedgerError(400, "Enter a growth rate between −50% and 50% a year.")
        }
        guard Self.horizonRange.contains(horizonYears) else { throw LedgerError(400, "Project between 1 and 30 years ahead.") }
        guard (0...Self.maxCents).contains(standardYearlyCents) else { throw LedgerError(400, "Enter standard yearly savings of $0 or more.") }
        guard Set(years.map(\.year)).count == years.count else { throw LedgerError(400, "Each year can only be listed once.") }
        for y in years {
            guard GOAL_YEARS.contains(y.year) else { throw LedgerError(400, "Enter a year between \(GOAL_YEARS.lowerBound) and \(GOAL_YEARS.upperBound).") }
            guard (0...Self.maxCents).contains(y.regularCents) else { throw LedgerError(400, "Savings for \(y.year) must be $0 or more.") }
            guard abs(y.lumpCents) <= Self.maxCents, (1...12).contains(y.lumpMonth) else { throw LedgerError(400, "Check the lump sum for \(y.year).") }
        }
    }
}

let PLAN_KEY = "savings_plan"

extension LedgerService {
    /// The saved plan, or the standard one ($50,000 a year, 5%, 5 years) if none has been saved.
    public func savingsPlan() throws -> SavingsPlan {
        guard let raw = try getSettings()[PLAN_KEY], !raw.isEmpty,
              let plan = try? JSONDecoder().decode(SavingsPlan.self, from: Data(raw.utf8)) else { return .standard }
        return SavingsPlan(yearlyReturn: plan.yearlyReturn, standardYearlyCents: plan.standardYearlyCents,
                           years: plan.years, horizonYears: plan.horizonYears)
    }

    public func saveSavingsPlan(_ plan: SavingsPlan) throws {
        try plan.validate()
        let data = try JSONEncoder().encode(plan)
        try setSetting(PLAN_KEY, String(decoding: data, as: UTF8.self))
    }

    /// Replaces every annual goal at once.
    public func replaceGoals(_ goals: [AnnualGoal]) throws {
        guard Set(goals.map(\.year)).count == goals.count else { throw LedgerError(400, "Each year can only have one goal.") }
        for g in goals {
            guard GOAL_YEARS.contains(g.year) else { throw LedgerError(400, "Enter a year between \(GOAL_YEARS.lowerBound) and \(GOAL_YEARS.upperBound).") }
            guard g.cents > 0, g.cents <= SavingsPlan.maxCents else { throw LedgerError(400, "The \(g.year) goal must be above $0.") }
        }
        let data = try JSONEncoder().encode(goals.sorted { $0.year < $1.year })
        try setSetting(GOALS_KEY, String(decoding: data, as: UTF8.self))
    }

    /// Everything on the Settings page, saved together: all of it or none of it.
    public func saveAllSettings(goals: [AnnualGoal], plan: SavingsPlan, toleranceCents: Int, holderRon: String, holderMel: String) throws {
        try db.tx {
            try replaceGoals(goals)
            try saveSavingsPlan(plan)
            try saveSettings(toleranceCents: toleranceCents, holderRon: holderRon, holderMel: holderMel)
        }
    }
}

extension SavingsPlan {
    /// "5%" / "6.5%" / "−2%".
    public static func percent(_ r: Double) -> String {
        let v = (r * 1000).rounded() / 10
        let s = v == v.rounded() ? String(Int(abs(v))) : String(format: "%.1f", abs(v))
        return (v < 0 ? "−" : "") + s + "%"
    }

    /// One sentence describing the plan between two months, for the Projection tab.
    public func summary(from: String, to: String) -> String {
        let y0 = Int(from.prefix(4)) ?? 0, y1 = Int(to.prefix(4)) ?? 0
        let inView = years.filter { (y0...y1).contains($0.year) }
        var s = "Saves \(Fmt.money(standardYearlyCents, decimals: false)) a year in monthly parts"
        if !inView.isEmpty {
            s += ", with \(inView.count) \(inView.count == 1 ? "year" : "years") set separately"
            let lumps = inView.map(\.lumpCents).filter { $0 != 0 }
            if !lumps.isEmpty {
                s += " (\(Fmt.signedMoney(lumps.reduce(0, +), decimals: false)) in lump sums)"
            }
        }
        return s + ", and earns \(Self.percent(yearlyReturn)) a year."
    }
}
