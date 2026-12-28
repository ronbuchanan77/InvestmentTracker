import Foundation
import Testing
@testable import InvestmentTracker
@testable import InvestmentTrackerCore

extension AppTests {
    @Test func deletingAMonthAndAccountDropsWhatWasTypedForThem() throws {
        let s = try Scratch()
        s.record("2025-01", ["A": 100])
        s.record("2025-02", ["A": 999])
        s.model.ledgerDrafts = ["2025-02": [s.id("A"): "$5"], "2025-01": [s.id("B"): "$7"]]

        s.model.deleteMonth("2025-02")
        #expect(s.model.errorMessage == nil)
        #expect(s.model.latest?.totalCents == 10000)
        #expect(Backup.safetyCopies(in: LedgerLocation.backupsDir).count == 1)

        #expect(!s.model.hasNoBalances(s.id("A")))
        #expect(s.model.hasNoBalances(s.id("B")))
        #expect(s.model.deleteAccount(s.id("B")) == nil)
        #expect(!s.model.accounts.contains { $0.id == s.id("B") })
        #expect(!s.model.hasUnsavedLedgerEdits)
    }
}
