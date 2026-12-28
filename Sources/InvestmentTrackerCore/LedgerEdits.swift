// Editing a month in the Ledger table: amounts typed into the cells are held as text until Save,
// then written in one transaction.
import Foundation

/// What Save would do with the amounts typed into a month's Ledger table.
public struct LedgerEditPlan: Equatable, Sendable {
    /// Balances that differ from what is recorded, in table order.
    public var changes: [BalanceEntry] = []
    /// Accounts whose typed text isn't an amount (or was cleared on a recorded balance; type 0 instead).
    public var invalid: Set<String> = []
    /// Those of `invalid` that are a negative amount.
    public var negative: Set<String> = []
    /// The month total if the plan were saved (invalid cells count at their recorded value).
    public var totalCents: Int64 = 0
    /// Accounts with a balance once saved.
    public var recordedCount = 0

    public var canSave: Bool { invalid.isEmpty && !changes.isEmpty }
    /// What to tell the user about the invalid amounts, or nil if there are none.
    public var problem: String? {
        if invalid.isEmpty { return nil }
        return negative.isEmpty ? "Type an amount, or 0 for an empty account." : Fmt.negativeBalanceMessage
    }
}

/// Compares the typed text per account (`drafts`, keyed by account ID) with the month's recorded rows.
/// Text equal to the recorded amount is no change; empty text on a missing balance is no change.
public func planLedgerEdits(rows: [MonthRow], drafts: [String: String]) -> LedgerEditPlan {
    var plan = LedgerEditPlan()
    for r in rows {
        var cents = r.balanceCents
        if let text = drafts[r.id] {
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                if r.balanceCents != nil { plan.invalid.insert(r.id) }
            } else if let c = Fmt.parseCents(text) {
                if c != r.balanceCents { plan.changes.append(BalanceEntry(accountId: r.id, cents: c)) }
                cents = c
            } else {
                plan.invalid.insert(r.id)
                if Fmt.moneyInputError(text) == Fmt.negativeBalanceMessage { plan.negative.insert(r.id) }
            }
        }
        if let cents { plan.totalCents += cents; plan.recordedCount += 1 }
    }
    return plan
}

/// The sentence that confirms a save on Enter balances: how much was saved (`changed` balances, or nil for a month's
/// first save) and the month's total, both counted the way the Ledger's table counts them.
public func saveNotice(_ data: MonthData, changed: Int?) -> String {
    let now = planLedgerEdits(rows: data.rows, drafts: [:])
    let n = changed ?? now.recordedCount
    let what = changed == nil ? "account\(n == 1 ? "" : "s")" : "balance\(n == 1 ? "" : "s") changed"
    return "\(Fmt.monthLabel(data.month)) saved: \(n) \(what), \(Fmt.money(now.totalCents)) total."
}

extension LedgerService {
    /// Saves the Ledger table's edits for a month, all or nothing. A changed balance is an adjustment
    /// (its first value is kept as the original, REQ-19); a balance that was missing is entered as manual.
    /// Returns how many balances changed.
    @discardableResult
    public func saveLedgerEdits(_ month0: String, _ entries: [BalanceEntry]) throws -> Int {
        let month = try normMonth(month0)
        if entries.isEmpty { return 0 }
        let recorded = Dictionary(try getMonth(month).rows.compactMap { r in r.balanceCents.map { (r.id, $0) } },
                                  uniquingKeysWith: { a, _ in a })
        return try db.tx {
            var changed = 0
            for e in entries {
                if let old = recorded[e.accountId] {
                    if old == e.cents { continue }
                    try adjustBalance(month, e.accountId, e.cents)
                } else {
                    try saveBalances(month, [e], source: "manual")
                }
                changed += 1
            }
            return changed
        }
    }
}
