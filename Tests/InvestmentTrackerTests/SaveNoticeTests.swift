import Foundation
import Testing
@testable import InvestmentTracker
@testable import InvestmentTrackerCore

extension AppTests {
    /// Opens Enter balances and fills in all three accounts of a new month.
    private func filled() throws -> Scratch {
        let s = try Scratch()
        s.model.section = .enter
        s.type("A", "$10.00"); s.type("B", "$20.00"); s.type("C", "$30.00")
        return s
    }

    @Test func eachKindOfSaveSaysWhatItDid() throws {
        let s = try filled()
        let label = Fmt.monthLabel(s.month)
        s.model.saveEnteredBalances()
        #expect(s.model.shownSection == .ledger && s.model.ledgerMonth == s.month)
        #expect(s.model.saveNotice == "\(label) saved: 3 accounts, $60.00 total.")

        s.model.section = .enter
        s.type("A", "$11.00")
        s.model.saveEnteredBalances()
        #expect(s.model.saveNotice == "\(label) saved: 1 balance changed, $61.00 total.")

        s.model.section = .enter
        try s.capture(["11-111": "$12.00", "22-222": "$20.00"]) // one new, one the same
        s.type("C", "$31.00")
        s.model.saveEnteredBalances()
        #expect(s.model.saveNotice == "\(label) saved: 2 balances changed, $63.00 total.")
    }

    @Test func theTotalIsTheLedgersEvenWithAClosedAccount() throws {
        let s = try filled()
        s.model.saveEnteredBalances()
        s.model.change { try $0.updateAccount(s.id("C"), AccountPatch(active: false)) }
        s.model.section = .enter
        s.type("A", "$11.00")
        s.model.saveEnteredBalances()
        #expect(s.model.saveNotice?.hasSuffix("$61.00 total.") == true)
    }

    @Test func theNoticeGoesWhenLeavingOrChangingMonth() throws {
        let s = try filled()
        s.model.saveEnteredBalances()
        s.model.section = .dashboard
        #expect(s.model.saveNotice == nil)
        s.model.section = .ledger
        #expect(s.model.saveNotice == nil)

        s.model.section = .enter
        s.type("A", "$11.00")
        s.model.saveEnteredBalances()
        s.model.ledgerMonth = s.month // the same month again
        #expect(s.model.saveNotice != nil)
        s.model.ledgerMonth = Fmt.addMonths(s.month, -1)
        #expect(s.model.saveNotice == nil)
    }

    @Test func theNoticeGoesWhenABalanceIsEdited() throws {
        let s = try filled()
        s.model.saveEnteredBalances()
        let row = try s.row("A")
        s.model.editLedger(row, "$10.00") // no edit
        #expect(s.model.saveNotice != nil)
        s.model.editLedger(row, "$10.0")
        s.model.editLedger(row, "$10")
        #expect(s.model.ledgerDrafts.isEmpty && s.model.saveNotice != nil)
        s.model.editLedger(row, "$1")
        #expect(s.model.saveNotice == nil && s.model.ledgerDrafts[s.month] == [row.id: "$1"])
    }

    @Test func openingTheLedgerAnotherWayShowsNoNotice() throws {
        let s = try filled()
        #expect(s.enter.save() != nil) // as the leave-page question saves
        s.model.section = .ledger
        #expect(s.model.saveNotice == nil)
        s.model.section = .dashboard
        s.model.showInLedger(s.month)
        #expect(s.model.saveNotice == nil)
    }

    @Test func aFailedSaveShowsNoNoticeAndStaysOnThePage() throws {
        let s = try filled()
        let lock = try Database(path: LedgerLocation.ledgerFile.path)
        try lock.exec("BEGIN IMMEDIATE")
        s.model.saveEnteredBalances()
        #expect(s.model.saveNotice == nil && s.model.shownSection == .enter)
        #expect(s.enter.hasUnsavedChanges && s.enter.unset.isEmpty)
        #expect(s.model.errorMessage == """
            \(Fmt.monthLabel(s.month)) wasn't saved. Your amounts are still on this page, so you can try again.
            SQLite error 5: database is locked
            """)
        try lock.exec("ROLLBACK")
        s.model.saveEnteredBalances()
        #expect(s.model.saveNotice != nil)
    }

    @Test func aSaveThatWorkedButCouldNotReloadIsNotCalledUnsaved() throws {
        let s = try filled()
        try #require(s.model.ledger).db.exec("DROP TABLE settings") // reading everything back now fails
        s.model.saveEnteredBalances()
        #expect(try s.row("A").balanceCents == 1000)
        #expect(!s.enter.hasUnsavedChanges)
        #expect(s.model.shownSection == .ledger && s.model.saveNotice != nil)
        let error = try #require(s.model.errorMessage)
        #expect(error.contains("settings") && !error.contains("wasn't saved"))
        #expect(!s.model.change { _ in }) // other callers still hear about it
    }
}
