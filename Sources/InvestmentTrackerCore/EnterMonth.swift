// The rules of the Enter balances page for one month: what each box holds, what counts as unsaved, what the page says
// about it, and what a save writes. Typed amounts are held as text until saved, and compared with the recorded
// balances by the Ledger's own planLedgerEdits.
import Foundation

public struct EnterMonth: Equatable, Sendable {
    /// What a portal showed for an account since the last save.
    public struct Capture: Codable, Equatable, Sendable {
        public let parsedCents: Int64
        /// The portal sign-in it came from.
        public let profile: String
    }

    /// A row's badge.
    public struct Status: Equatable, Sendable {
        public let text: String
        public var warn = false
        public var help = ""
    }

    /// The line at the bottom left of the page.
    public struct Footer: Equatable, Sendable {
        public enum Kind: Sendable { case problem, unsaved, missing, saved }
        public let kind: Kind
        public let text: String
    }

    public private(set) var data: MonthData
    /// Text typed, copied or captured, by account ID. It may equal the recorded amount, which is no change.
    public private(set) var drafts: [String: String] = [:]
    public private(set) var captures: [String: Capture] = [:]
    /// What saving would do, kept up to date with the above.
    private var plan = LedgerEditPlan()

    public init(_ data: MonthData) { self.data = data; replan() }

    public var month: String { data.month }
    /// True when the month has recorded balances: the page then edits them instead of asking for every account.
    public var isSaved: Bool { data.exists }
    /// The accounts the page lists. A closed account's recorded balance isn't listed, but stays in the month's total.
    public var rows: [MonthRow] { data.rows.filter(\.account.active) }

    // ----- editing -----

    public mutating func type(_ id: String, _ text: String) { drafts[id] = text; replan() }

    /// Puts a portal's balances into the boxes. With `keepingTyped`, a balance already captured at the same amount is
    /// left alone, so staging the same page again doesn't undo what was typed over it.
    public mutating func capture(_ staging: Staging, profile: String, keepingTyped: Bool = false) {
        let before = captures
        captures = captures.filter { $0.value.profile != profile }
        for r in staging.rows {
            guard let id = r.accountId else { continue }
            let c = Capture(parsedCents: r.parsedCents, profile: profile)
            captures[id] = c
            if !(keepingTyped && before[id] == c) { drafts[id] = Fmt.money(r.parsedCents) }
        }
        replan()
    }

    /// Moves to the month as it is now recorded. Unsaved amounts and captures are kept and compared with the new
    /// balances; text that only repeated a balance that has since changed was no edit, and goes.
    public mutating func rebase(on new: MonthData) {
        func saved(_ d: MonthData) -> [String: Int64] {
            Dictionary(d.rows.compactMap { r in r.balanceCents.map { (r.id, $0) } }, uniquingKeysWith: { a, _ in a })
        }
        let old = saved(data), now = saved(new)
        drafts = drafts.filter { id, text in
            guard let was = old[id], was != now[id], Self.cents(text) == was else { return true }
            return captures[id]?.parsedCents == was
        }
        data = new
        replan()
    }

    /// What would be lost on quitting: the boxes that differ from the ledger, or nil if none does.
    public var unsaved: MonthDraft? {
        let ids = plan.invalid.union(plan.changes.map(\.accountId))
        guard !ids.isEmpty else { return nil }
        return MonthDraft(amounts: drafts.filter { ids.contains($0.key) }, captures: captures.filter { ids.contains($0.key) })
    }

    /// Puts kept amounts back into their boxes. Those for accounts the page no longer lists are left out.
    public mutating func restore(_ kept: MonthDraft) {
        let listed = Set(rows.map(\.id))
        drafts.merge(kept.amounts.filter { listed.contains($0.key) }) { _, new in new }
        captures.merge(kept.captures.filter { listed.contains($0.key) }) { _, new in new }
        replan()
    }

    /// The amount in a box. A decimal point just typed ("$5.") doesn't make it invalid.
    private static func cents(_ text: String) -> Int64? { Fmt.parseCents(Fmt.tidyMoneyInput(text)) }

    private mutating func replan() {
        let listed = Set(rows.map(\.id))
        plan = planLedgerEdits(rows: data.rows, drafts: drafts.filter { listed.contains($0.key) }.mapValues { Fmt.tidyMoneyInput($0) })
    }

    // ----- each box -----

    /// Empty while there is nothing recorded or typed: the box then shows its prompt.
    public func text(_ r: MonthRow) -> String { drafts[r.id] ?? r.balanceCents.map { Fmt.money($0) } ?? "" }

    /// True when a box holds text that can't be saved. An empty box is only unfilled.
    public func isInvalid(_ r: MonthRow) -> Bool {
        plan.invalid.contains(r.id) && !text(r).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func amount(_ r: MonthRow) -> Int64? { drafts[r.id].map(Self.cents) ?? r.balanceCents }

    /// True while an account has no balance: none recorded and none typed, or a box without a valid amount.
    public func needsBalance(_ r: MonthRow) -> Bool { amount(r) == nil }

    private func isChanged(_ r: MonthRow) -> Bool { plan.changes.contains { $0.accountId == r.id } }

    public func status(_ r: MonthRow) -> Status? {
        if plan.negative.contains(r.id) {
            return Status(text: "Negative", warn: true, help: Fmt.negativeBalanceMessage)
        }
        if plan.invalid.contains(r.id) {
            return Status(text: "Not a number", warn: true, help: "Enter a number like 12,345.67 (no negatives).")
        }
        if needsBalance(r) { return Status(text: "Missing", warn: true) }
        let read = captures[r.id].map { "Read from the portal: \(Fmt.money($0.parsedCents))" }
        if let c = captures[r.id], isLargeChange(c.parsedCents, from: r.balanceCents ?? r.priorCents) {
            return Status(text: "Large change", warn: true, help: "\(read!). More than 20% different from the previous value")
        }
        if isSaved && isChanged(r) {
            let was = r.balanceCents.map { " Was \(Fmt.money($0))" } ?? ""
            return Status(text: "Edited", warn: true, help: (read.map { "\($0). " } ?? "") + "Not saved yet." + was)
        }
        if let read { return Status(text: "Captured", help: read) }
        return isSaved ? Status(text: "Saved") : nil
    }

    /// What VoiceOver calls a box.
    public func spokenLabel(_ r: MonthRow) -> String {
        "Balance for \(spokenName(r))" + (needsBalance(r) && !plan.invalid.contains(r.id) ? ", missing" : "")
    }

    /// The account's name in the labels of its row's controls.
    public func spokenName(_ r: MonthRow) -> String { r.account.spokenName(among: data.rows.map(\.account)) }

    // ----- the page -----

    public var unfilled: [MonthRow] { rows.filter(needsBalance) }
    /// True when a box differs from its recorded amount, or an account without one has been given one.
    public var isDirty: Bool { !plan.changes.isEmpty || !plan.invalid.isEmpty }

    /// Why the amounts can't be saved as they stand, or nil.
    public var saveBlocker: String? {
        if !plan.negative.isEmpty { return Fmt.negativeBalanceMessage }
        let n = unfilled.count
        if isSaved {
            return plan.invalid.isEmpty ? nil
                : "\(Fmt.monthLabel(month)) has a balance that isn't an amount (type 0 for an empty account)."
        }
        return n == 0 ? nil
            : "\(n) account\(n > 1 ? "s" : "") still need\(n > 1 ? "" : "s") a balance, so \(Fmt.monthLabel(month)) can't be saved yet."
    }
    public var canSave: Bool { !plan.changes.isEmpty && saveBlocker == nil }

    public var footer: Footer? {
        if !plan.negative.isEmpty { return Footer(kind: .problem, text: Fmt.negativeBalanceMessage) }
        let n = unfilled.count
        guard isSaved else {
            return n == 0 ? nil : Footer(kind: .missing,
                text: "\(n) account\(n > 1 ? "s" : "") still need\(n > 1 ? "" : "s") a balance. Type 0 for an empty account.")
        }
        if let problem = plan.problem { return Footer(kind: .problem, text: problem) }
        if isDirty { return Footer(kind: .unsaved, text: "You have unsaved changes") }
        if n > 0 {
            return Footer(kind: .missing,
                text: "\(n) account\(n > 1 ? "s have" : " has") no balance for \(Fmt.monthLabel(month)). Type 0 for an empty account.")
        }
        return Footer(kind: .saved, text: "All changes saved")
    }

    // ----- the cards -----

    /// True while a month that was never saved has nothing entered.
    public var isBlank: Bool { plan.recordedCount == 0 }
    /// The month's total as the Ledger would show it once saved.
    public var totalCents: Int64 { plan.totalCents }
    /// The total of the accounts the page lists, for the line under its table.
    public var listedCents: Int64 {
        plan.totalCents - data.rows.filter { !$0.account.active }.reduce(0) { $0 + ($1.balanceCents ?? 0) }
    }
    public var priorCents: Int64 { data.rows.compactMap(\.priorCents).reduce(0, +) }
    public var filledCount: Int { rows.count - unfilled.count }

    /// Shown instead of the comparison and goal figures, which would mislead while any account has no balance.
    public var enteredCaption: String? { unfilled.isEmpty ? nil : "\(filledCount) of \(rows.count) entered" }

    public var filledCaption: String {
        let changes = plan.changes.count, n = unfilled.count
        if isSaved && changes > 0 { return "\(changes) change\(changes == 1 ? "" : "s") to save" }
        if n > 0 { return "\(n) still to fill in" }
        return isSaved ? "All saved" : "Ready to save"
    }

    /// How many balances came from a portal, and how many were typed. On a saved month a captured amount that was
    /// typed over counts as adjusted, which is how it is recorded.
    public var sources: (captured: Int, typed: Int) {
        let filled = rows.filter { !needsBalance($0) }
        let captured = filled.filter { r in
            guard isSaved else { return captures[r.id] != nil }
            if let c = captures[r.id], c.parsedCents == amount(r) { return true }
            return !isChanged(r) && r.source == "scrape"
        }.count
        return (captured, filled.count - captured)
    }
    public var typedCaption: String { "\(sources.typed) \(isSaved ? "typed or adjusted" : "typed by hand")" }

    /// The goal card's title, or nil when there is no balance to measure yet.
    public var goalTitle: String? {
        guard !isBlank else { return nil }
        return "\(month.prefix(4)) goal" + (plan.changes.isEmpty ? "" : " after saving")
    }

    /// A portal tile's line before anything is captured from it: how many of the accounts it reads are recorded.
    public func savedLine(reading ids: [String]) -> String {
        let n = data.rows.filter { ids.contains($0.id) && $0.balanceCents != nil }.count
        if n == 0 { return "Not captured" }
        return n < ids.count ? "\(n) of \(ids.count) accounts saved" : "\(n) account\(n == 1 ? "" : "s") saved"
    }

    // ----- saving -----

    /// What to write: only what differs from the ledger. An amount captured at a new value is a captured balance.
    /// One typed over a capture that matched the ledger is a correction of the recorded balance.
    public var entries: (typed: [BalanceEntry], captured: [CapturedEntry]) {
        var typed: [BalanceEntry] = [], captured: [CapturedEntry] = []
        let saved = Dictionary(data.rows.map { ($0.id, $0.balanceCents) }, uniquingKeysWith: { a, _ in a })
        for e in plan.changes {
            if let c = captures[e.accountId], c.parsedCents != saved[e.accountId] ?? nil {
                captured.append(CapturedEntry(accountId: e.accountId, parsedCents: c.parsedCents, cents: e.cents))
            } else {
                typed.append(e)
            }
        }
        return (typed, captured)
    }
}
