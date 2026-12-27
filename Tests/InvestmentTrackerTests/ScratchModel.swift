import Foundation
import Testing
@testable import InvestmentTracker
@testable import InvestmentTrackerCore

/// Holds the tests that open an AppModel. One at a time: where the ledger lives is set for the whole process.
@Suite(.serialized) @MainActor struct AppTests {}

/// An AppModel on its own ledger in a new temporary folder, never the real one: three accounts, "A" to "C",
/// the first two at a bank with a portal.
@MainActor
final class Scratch {
    let model = AppModel()
    let folder: URL
    let month = Fmt.currentMonth()
    private(set) var ids: [String: String] = [:]
    let bank: Int64
    let owner: Int64
    var enter: EnterSession { model.enter }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("InvestmentTrackerTests-\(UUID().uuidString)")
        setenv("INVESTMENT_TRACKER_DATA_DIR", folder.path, 1)
        try #require(LedgerLocation.ledgerFile.path.hasPrefix(folder.path)) // before anything is opened
        model.open()
        let L = try #require(model.ledger)
        owner = try L.createOwner(name: "Alex").id
        bank = try L.createInstitution(name: "Maple", portalURL: "https://maple.example/sign-in").id
        let other = try L.createInstitution(name: "Pension").id
        for (name, inst, text) in [("A", bank, "11-111"), ("B", bank, "22-222"), ("C", other, nil)] {
            ids[name] = try L.createAccount(NewAccount(institutionId: inst, ownerId: owner, name: name, matchText: text)).id
        }
        try model.reload()
        enter.loadIfNeeded()
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func id(_ name: String) -> String { ids[name]! }
    func type(_ name: String, _ text: String) { enter.setValue(id(name), text) }

    /// Records balances the way an earlier month's save did, without going through the page.
    func record(_ month: String, _ dollars: [String: Int64]) {
        model.change { L in
            try L.saveBalances(month, dollars.sorted { $0.key < $1.key }.map { BalanceEntry(accountId: id($0.key), cents: $0.value * 100) })
        }
    }

    /// The bank's accounts page, read by the app: account number → balance.
    func capture(_ balances: [String: String]) throws {
        let p = try #require(model.profiles.first)
        let rows = [["Account", "Account number", "Balance"]] + balances.sorted { $0.key < $1.key }.map { ["Account", $0.key, $0.value] }
        let payload = PagePayload(url: p.url.absoluteString, title: "Accounts",
                                  text: rows.map { $0.joined(separator: "  ") }.joined(separator: "\n"), rows: rows)
        enter.receive(p, payload, model.parse(p, payload))
    }

    func row(_ name: String, _ month: String? = nil) throws -> MonthRow {
        try #require(model.month(month ?? self.month)?.rows.first { $0.id == id(name) })
    }
    func history(_ name: String) -> [String] { model.audit(month, id(name)).map(\.action) }
}
