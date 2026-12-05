// Five-year net-worth projections for the dashboard's Projection tab.
import Foundation

/// Two projections that start from the latest month-end balance and run forward month by month.
public struct Projection: Sendable, Equatable {
    /// "YYYY-MM" for each projected point; index 0 is the latest actual month, so the lines join the history.
    public let months: [String]
    /// The past growth trend carried forward.
    public let trendCents: [Int64]
    /// A fixed yearly deposit plus a fixed yearly return.
    public let planCents: [Int64]
    /// The trend's growth rate, as a yearly rate (0.08 = 8% a year).
    public let trendAnnualRate: Double
    /// How many months of history the trend was fitted to.
    public let basisMonths: Int
    /// First projected month where the leading line changes, if the lines cross.
    public let crossover: String?

    public var finalTrend: Int64 { trendCents.last ?? 0 }
    public var finalPlan: Int64 { planCents.last ?? 0 }
}

public enum ProjectionSettings {
    public static let years = 5
    public static let lookbackMonths = 36
    public static let yearlyDepositCents: Int64 = 5_000_000 // $50,000
    public static let yearlyReturn = 0.05
}

/// Builds both projections from the month-end series.
///
/// Trend: a least-squares fit of log(balance) against month over the last `lookback` months gives a steady
/// compound monthly growth rate, which is then applied to the latest balance. Fitting the whole window rather than
/// comparing two endpoints keeps one unusual month from skewing the result. Incomplete months are left out of the
/// fit (they understate the total) unless that would leave fewer than two months.
///
/// Plan: the yearly deposit is added in equal monthly parts and the yearly return is compounded monthly,
/// so after 12 months the balance has grown by exactly `yearlyReturn` plus the deposits and their growth.
public func buildProjection(_ series: [SeriesPoint],
                            years: Int = ProjectionSettings.years,
                            lookback: Int = ProjectionSettings.lookbackMonths,
                            yearlyDepositCents: Int64 = ProjectionSettings.yearlyDepositCents,
                            yearlyReturn: Double = ProjectionSettings.yearlyReturn) -> Projection? {
    guard let latest = series.last, latest.totalCents > 0 else { return nil }
    let window = Array(series.suffix(lookback))
    let complete = window.filter { !$0.incomplete && $0.totalCents > 0 }
    let fitted = complete.count >= 2 ? complete : window.filter { $0.totalCents > 0 }
    guard fitted.count >= 2 else { return nil }

    // x = months since the first fitted month (gaps in the history are respected), y = ln(balance).
    let base = monthIndex(fitted[0].month)
    let xs = fitted.map { Double(monthIndex($0.month) - base) }
    let ys = fitted.map { log(Double($0.totalCents)) }
    let n = Double(xs.count), mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
    let sxx = zip(xs, xs).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - mx) }
    let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
    let slope = sxx > 0 ? sxy / sxx : 0 // log growth per month

    let steps = years * 12
    let start = Double(latest.totalCents)
    let r = pow(1 + yearlyReturn, 1.0 / 12) - 1
    let deposit = Double(yearlyDepositCents) / 12

    var months: [String] = [], trend: [Int64] = [], plan: [Int64] = []
    var p = start
    for k in 0...steps {
        if k > 0 { p = p * (1 + r) + deposit }
        months.append(Fmt.addMonths(latest.month, k))
        trend.append(Int64((start * exp(slope * Double(k))).rounded()))
        plan.append(Int64(p.rounded()))
    }

    var crossover: String?
    // Both lines start at the same balance, so compare from the first projected month on.
    for k in stride(from: 2, through: steps, by: 1) where (trend[k] > plan[k]) != (trend[k - 1] > plan[k - 1]) {
        crossover = months[k]; break
    }

    let first = monthIndex(window[0].month)
    return Projection(months: months, trendCents: trend, planCents: plan,
                      trendAnnualRate: exp(slope * 12) - 1,
                      basisMonths: monthIndex(latest.month) - first + 1,
                      crossover: crossover)
}

private func monthIndex(_ m: String) -> Int {
    let p = m.split(separator: "-").compactMap { Int($0) }
    return p.count == 2 ? p[0] * 12 + p[1] - 1 : 0
}
