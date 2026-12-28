// Amounts typed or captured on Enter balances and not yet saved, kept in a JSON file beside the ledger so that
// quitting doesn't lose them. They are never part of the ledger, so no total or chart can count them.
import Foundation

/// One month's unsaved amounts.
public struct MonthDraft: Codable, Equatable, Sendable {
    /// Text per account ID, as typed or captured.
    public var amounts: [String: String]
    /// What a portal showed, for those amounts that came from one.
    public var captures: [String: EnterMonth.Capture]

    public init(amounts: [String: String], captures: [String: EnterMonth.Capture] = [:]) {
        self.amounts = amounts
        self.captures = captures
    }
}

public struct DraftStore: Sendable {
    public let file: URL
    public init(file: URL) { self.file = file }

    /// Every month's draft, by "YYYY-MM". A missing or unreadable file holds none.
    private var all: [String: MonthDraft] {
        (try? JSONDecoder().decode([String: MonthDraft].self, from: Data(contentsOf: file))) ?? [:]
    }

    public var isEmpty: Bool { all.isEmpty }
    public func draft(for month: String) -> MonthDraft? { all[month] }

    /// Replaces a month's draft; nil removes it.
    public func keep(_ draft: MonthDraft?, for month: String) throws {
        var months = all
        guard months[month] != draft else { return }
        months[month] = draft
        if months.isEmpty { try removeAll() }
        else { try JSONEncoder().encode(months).write(to: file, options: .atomic) }
    }

    public func removeAll() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
