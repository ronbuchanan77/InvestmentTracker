import Foundation

/// Which years and months the ledger's Year/Month pickers offer: every month from the first recorded one
/// up to the current month (or the last recorded one, if that is later). With nothing recorded, just the current month.
public struct LedgerMonths: Equatable, Sendable {
    public let first: String
    public let last: String
    public let current: String

    /// `recorded` is any list of "YYYY-MM" months (order doesn't matter); `current` is today's month.
    public init(recorded: [String], current: String) {
        self.current = current
        first = min(recorded.min() ?? current, current)
        last = max(recorded.max() ?? current, current)
    }

    /// Years offered, newest first.
    public var years: [Int] {
        let (a, b) = (Self.year(first), Self.year(last))
        return Array((a...b).reversed())
    }

    /// Month numbers (1–12) offered for `year`, in calendar order. Empty for a year outside the range.
    public func months(in year: Int) -> [Int] {
        guard years.contains(year) else { return [] }
        let lo = year == Self.year(first) ? Self.monthNumber(first) : 1
        let hi = year == Self.year(last) ? Self.monthNumber(last) : 12
        return Array(lo...hi)
    }

    /// `month` moved into the offered range.
    public func clamp(_ month: String) -> String { min(max(month, first), last) }

    /// The month to show after picking `year`: the same calendar month if that year offers it, otherwise the nearest one.
    public func selecting(year: Int, from month: String) -> String {
        let offered = months(in: year)
        guard let lo = offered.first, let hi = offered.last else { return clamp(month) }
        let m = min(max(Self.monthNumber(month), lo), hi)
        return Self.make(year, m)
    }

    public static func make(_ year: Int, _ month: Int) -> String { String(format: "%04d-%02d", year, month) }
    public static func year(_ m: String) -> Int { Int(m.prefix(4)) ?? 0 }
    public static func monthNumber(_ m: String) -> Int { Int(m.suffix(2)) ?? 1 }
}
