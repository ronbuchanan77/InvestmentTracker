// What the keyboard and VoiceOver need in place of dragging and hovering.
import Foundation

/// Where a one-step move puts an account: just before `before`, or last when nil, as `moveAccount` takes it.
public struct AccountMove: Equatable, Sendable {
    public let before: String?
}

/// One step up or down among the accounts `shown` (all of them, or a search's), within the active or the inactive
/// group. nil when there is nowhere to go. `all` is every account in display order.
public func accountMove(_ id: String, up: Bool, shown: [Account], all: [Account]) -> AccountMove? {
    guard let account = shown.first(where: { $0.id == id }) else { return nil }
    let group = shown.filter { $0.active == account.active }.map(\.id)
    guard let i = group.firstIndex(of: id), group.indices.contains(up ? i - 1 : i + 1) else { return nil }
    if up { return AccountMove(before: group[i - 1]) }
    // Down is "before whatever follows the neighbour".
    let after = all.drop { $0.id != group[i + 1] }.dropFirst().first
    return AccountMove(before: after?.id)
}

/// A month of the net worth line in words: what hovering over it shows.
public func spokenChartValue(_ p: SeriesPoint, goalCents: Int64? = nil) -> String {
    var parts = ["Net worth \(Fmt.money(p.totalCents))"]
    if let change = p.momCents {
        let pct = p.momPct.map { " (\(String(format: "%.2f%%", abs($0) * 100)))" } ?? ""
        parts.append(change == 0 ? "no change from last month"
                     : "\(change > 0 ? "up" : "down") \(Fmt.money(abs(change)))\(pct) from last month")
    }
    if let goal = goalCents {
        let d = p.totalCents - goal
        parts.append("goal line \(Fmt.money(goal))")
        parts.append("\(d >= 0 ? "ahead" : "behind") by \(Fmt.money(abs(d)))")
    }
    return (parts + missingWords(p)).joined(separator: ", ")
}

/// A month of one owner's, institution's or tax bucket's area.
public func spokenChartValue(_ p: SeriesPoint, series: String, in dim: ChartDimension) -> String {
    let v = dim.split(p)[series] ?? 0
    let share = p.totalCents != 0
        ? [String(format: "%.1f%% of net worth ", Double(v) / Double(p.totalCents) * 100) + Fmt.money(p.totalCents)] : []
    return (["\(series) \(Fmt.money(v))"] + share + missingWords(p)).joined(separator: ", ")
}

private func missingWords(_ p: SeriesPoint) -> [String] {
    p.incomplete ? ["incomplete: \(p.missing.count) account\(p.missing.count == 1 ? "" : "s") missing"] : []
}
