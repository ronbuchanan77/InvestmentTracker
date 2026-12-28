// UX-1: amounts typed or captured and not yet saved are kept on disk, month by month, and never count as balances.
import Foundation
import Testing
@testable import InvestmentTracker
@testable import InvestmentTrackerCore

extension AppTests {
    /// The app started again on the same files.
    private func restarted() throws -> AppModel {
        let model = AppModel()
        model.open()
        model.enter.loadIfNeeded()
        _ = try #require(model.enter.page)
        return model
    }

    @Test func typedAmountsAreThereAfterQuittingAndReopening() throws {
        let s = try Scratch()
        s.type("A", "$10.00"); s.type("B", "$20.00")
        let reopened = try restarted()
        let page = try #require(reopened.enter.page)
        #expect(page.rows.map(page.text) == ["$10.00", "$20.00", ""])
        #expect(reopened.enter.hasUnsavedChanges)
    }

    @Test func draftsAreNotBalances() throws {
        let s = try Scratch()
        s.type("A", "$10.00")
        let reopened = try restarted()
        #expect(reopened.enter.hasUnsavedChanges)
        #expect(reopened.series.isEmpty)
        #expect(reopened.month(s.month)?.exists == false)
    }

    @Test func eachMonthKeepsItsOwnAmounts() throws {
        let s = try Scratch()
        let earlier = Fmt.addMonths(s.month, -1)
        s.type("A", "$10.00")
        s.enter.load(earlier)
        s.type("B", "$20.00")
        s.enter.load(s.month)
        var page = try #require(s.enter.page)
        #expect(page.rows.map(page.text) == ["$10.00", "", ""])
        s.enter.load(earlier)
        page = try #require(s.enter.page)
        #expect(page.rows.map(page.text) == ["", "$20.00", ""])
    }

    @Test func capturedAmountsComeBackAsCaptured() throws {
        let s = try Scratch()
        try s.capture(["11-111": "$10.00", "22-222": "$20.00"])
        let reopened = try restarted()
        #expect(reopened.enter.page?.captures.count == 2)
        reopened.enter.setValue(s.id("C"), "$30.00")
        #expect(reopened.enter.save() != nil)
        let rows = try #require(reopened.month(s.month)).rows
        #expect(rows.first { $0.id == s.id("A") }?.source == "scrape")
        #expect(rows.first { $0.id == s.id("C") }?.source == "manual")
    }

    @Test func savedAmountsAreNoLongerDrafts() throws {
        let s = try Scratch()
        s.type("A", "$10.00"); s.type("B", "$20.00"); s.type("C", "$30.00")
        #expect(s.enter.save() != nil)
        s.model.change { try $0.saveLedgerEdits(s.month, [BalanceEntry(accountId: s.id("A"), cents: 1500)]) }
        let reopened = try restarted()
        let page = try #require(reopened.enter.page)
        #expect(page.rows.map(page.text) == ["$15.00", "$20.00", "$30.00"])
        #expect(!reopened.enter.hasUnsavedChanges)
    }

    @Test func discardedAmountsStayDiscarded() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        s.type("A", "$11.00")
        s.model.revertEnteredBalances()
        #expect(!s.enter.hasUnsavedChanges)
        #expect(try !restarted().enter.hasUnsavedChanges)
    }

    @Test func restoringABackupDiscardsDraftsAndSaysSo() throws {
        let s = try Scratch()
        let backup = s.folder.appendingPathComponent("older.db")
        try Backup.backUp(try #require(s.model.ledger), to: backup)
        s.type("A", "$10.00")
        s.enter.load(Fmt.addMonths(s.month, -1)) // the drafts aren't on the page showing
        let request = try #require(s.model.restoreRequest(backup))
        #expect(request.message.hasSuffix("Your unsaved changes will be discarded."))
        #expect(s.model.restore(from: backup) != nil)
        s.enter.load(s.month)
        #expect(!s.enter.hasUnsavedChanges)
    }

    @Test func theRestoredNoticeShowsOnlyForRestoredAmounts() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        s.type("A", "$11.00")
        #expect(!s.enter.showsRestoredNotice) // typed just now
        let reopened = try restarted()
        #expect(reopened.enter.showsRestoredNotice)
        reopened.enter.setValue(s.id("A"), "$10.00") // back to the recorded amount
        reopened.enter.setValue(s.id("B"), "$21.00")
        #expect(!reopened.enter.showsRestoredNotice)
    }

    @Test func keepingForLaterIsRememberedForEveryMonth() throws {
        let s = try Scratch()
        let earlier = Fmt.addMonths(s.month, -1)
        s.type("A", "$10.00")
        s.enter.keepForLater()
        s.enter.load(earlier)
        s.type("B", "$20.00")
        s.enter.keepForLater()
        s.enter.load(s.month)
        #expect(s.enter.isSetAsideForLater)
        s.enter.load(earlier)
        #expect(s.enter.isSetAsideForLater)
        s.type("B", "$21.00") // changed since, so leaving asks again
        #expect(!s.enter.isSetAsideForLater)
    }

    @Test func aRestoredUntouchedDraftCountsAsKept() throws {
        let s = try Scratch()
        s.type("A", "$10.00")
        #expect(!s.enter.isSetAsideForLater) // typed just now
        let reopened = try restarted()
        #expect(reopened.enter.isSetAsideForLater)
        reopened.enter.setValue(s.id("B"), "$20.00")
        #expect(!reopened.enter.isSetAsideForLater)
    }
}
