// Chart maths for the dashboard, ported from client/src/pages/Dashboard.tsx and client/src/ChangeChart.tsx.
import Foundation

/// What the net worth chart breaks the total down by.
public enum ChartDimension: String, CaseIterable, Identifiable, Sendable {
    case total = "Net worth", owner = "By owner", institution = "By institution", bucket = "By tax bucket"
    public var id: String { rawValue }

    public func split(_ p: SeriesPoint) -> [String: Int64] {
        switch self {
        case .owner: p.byOwner
        case .institution: p.byInstitution
        case .bucket: p.byBucket
        case .total: ["Net worth": p.totalCents]
        }
    }

    /// Series names present in `points`, in display order: owners in `ownerOrder` (the Owners tab's order), then
    /// anything else alphabetically.
    public func keys(in points: [SeriesPoint], ownerOrder: [String] = []) -> [String] {
        let set = Set(points.flatMap { split($0).keys })
        if self == .owner { return ownerOrder.filter(set.contains) + set.subtracting(ownerOrder).sorted() }
        return set.sorted()
    }
}

/// Time range of the dashboard: number of trailing months, 0 = all time.
public enum ChartRange: Int, CaseIterable, Identifiable, Sendable {
    case sixMonths = 6, oneYear = 12, threeYears = 36, all = 0
    public var id: Int { rawValue }
    public var label: String {
        switch self { case .sixMonths: "6M"; case .oneYear: "1Y"; case .threeYears: "3Y"; case .all: "All time" }
    }
    public func slice(_ s: [SeriesPoint]) -> [SeriesPoint] { rawValue == 0 ? s : Array(s.suffix(rawValue)) }
}

/// Whether there is enough history to draw the net worth and change charts.
public func hasChartHistory(_ series: [SeriesPoint]) -> Bool { series.count >= 2 }

/// One bar of the change waterfall.
public struct ChangeStep: Identifiable, Hashable, Sendable {
    public var id: String { label }
    public let label: String
    public let from: String?
    public let to: String
    public let startCents: Int64
    public let endCents: Int64
    public let changeCents: Int64
    public let pct: Double?
    public let incomplete: Bool
    public var low: Int64 { min(startCents, endCents) }
    public var high: Int64 { max(startCents, endCents) }
}

private func step(_ label: String, _ from: SeriesPoint?, _ to: SeriesPoint) -> ChangeStep {
    let start = from?.totalCents ?? 0
    let change = to.totalCents - start
    return ChangeStep(label: label, from: from?.month, to: to.month, startCents: start, endCents: to.totalCents,
                      changeCents: change, pct: start != 0 ? Double(change) / Double(start) : nil,
                      incomplete: to.incomplete || (from?.incomplete ?? false))
}

/// Waterfall of net-worth changes. Ranges over a year (or all time, months = 0) show one bar per calendar year,
/// measured from the previous year's last snapshot; a year or less shows one bar per month vs the previous snapshot.
/// The first bar of the whole history starts from $0, since there is nothing before it.
public func buildSteps(_ series: [SeriesPoint], months: Int) -> (yearly: Bool, steps: [ChangeStep]) {
    let yearly = months == 0 || months > 12
    guard !series.isEmpty else { return (yearly, []) }
    let firstIdx = months == 0 ? 0 : max(0, series.count - months)
    if !yearly {
        let steps = (firstIdx..<series.count).compactMap { i -> ChangeStep? in
            i == 0 ? nil : step(Fmt.shortMonth(series[i].month), series[i - 1], series[i]) // first month has nothing to compare
        }
        return (yearly, steps)
    }
    let startYear = String(series[firstIdx].month.prefix(4))
    var years: [String] = [], lastOfYear: [String: SeriesPoint] = [:]
    for p in series {
        let y = String(p.month.prefix(4))
        if lastOfYear[y] == nil { years.append(y) }
        lastOfYear[y] = p
    }
    let steps = years.filter { $0 >= startYear }.map { y -> ChangeStep in
        let end = lastOfYear[y]!
        let prior = series.last { $0.month.prefix(4) < y }
        return step(end.month.hasSuffix("-12") ? y : "\(y) YTD", prior, end)
    }
    return (yearly, steps)
}

/// Rounds axis bounds and ticks to a 1/2/2.5/5 × 10ⁿ step so the axis reads $250,000, $500,000…
public func niceAxis(_ lo: Double, _ hi: Double, count: Double = 5) -> (domain: ClosedRange<Double>, ticks: [Double]) {
    let raw = max(hi - lo, 1) / count
    let mag = pow(10, floor(log10(raw)))
    let stepSize = [1, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= raw }!
    let a = floor(lo / stepSize) * stepSize, b = ceil(hi / stepSize) * stepSize
    var ticks: [Double] = []
    var t = a
    while t <= b + stepSize / 2 { ticks.append(t); t += stepSize }
    return (a...b, ticks)
}
