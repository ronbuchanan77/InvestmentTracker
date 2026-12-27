import Foundation
import Testing
@testable import InvestmentTracker
@testable import InvestmentTrackerCore

extension AppTests {
    @Test func aSavedMonthIsNotBlankOnReturn() throws {
        let s = try Scratch()
        s.type("A", "$10.00"); s.type("B", "$20.00"); s.type("C", "$30.00")
        #expect(s.enter.save() != nil)
        #expect(s.enter.unset.isEmpty)
        #expect(!s.enter.hasUnsavedChanges)
    }

    @Test func aTypedCorrectionIsAdjustedAndLeavesOtherAccountsAlone() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        s.enter.load(s.month)
        s.type("A", "$11.00")
        #expect(s.enter.saveBlocker == nil) // so leaving the page offers Save
        #expect(s.enter.save() != nil)
        #expect(try s.row("A").balanceCents == 1100)
        #expect(try s.row("A").adjusted)
        #expect(try s.row("A").originalCents == 1000)
        #expect(s.history("A") == ["create", "adjust"])
        #expect(s.history("B") == ["create"])
    }

    @Test func typingTheSavedAmountBackClearsUnsaved() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        s.enter.load(s.month)
        s.type("A", "$11.00")
        #expect(s.enter.hasUnsavedChanges)
        s.type("A", "$10")
        #expect(!s.enter.hasUnsavedChanges)
    }

    @Test func anAccountAddedElsewhereAppearsAndTypedAmountsSurvive() throws {
        let s = try Scratch()
        s.type("A", "$1,23") // mid-typing
        s.type("B", "$20.00"); s.type("C", "$30.00")
        s.model.change { try $0.createAccount(NewAccount(institutionId: s.bank, ownerId: s.owner, name: "D")) }
        #expect(s.enter.rows.count == 4)
        #expect(s.enter.unset.map(\.account.name) == ["D"])
        #expect(s.enter.saveBlocker != nil)
        #expect(s.enter.hasUnsavedChanges)
        let page = try #require(s.enter.page)
        #expect(page.rows.filter { $0.account.name != "D" }.map(page.text) == ["$1,23", "$20.00", "$30.00"])
    }

    @Test func clearingASavedBoxAloneIsUnsavedSoLeavingAsks() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        s.type("A", "")
        #expect(s.enter.hasUnsavedChanges)
        #expect(!s.enter.canSave && s.enter.saveBlocker != nil)
    }

    @Test func aClearedBoxOnANewMonthNeedsABalance() throws {
        let s = try Scratch()
        s.type("A", "$10.00"); s.type("B", "$20.00"); s.type("C", "")
        #expect(s.enter.unset.map(\.account.name) == ["C"])
        #expect(s.enter.saveBlocker != nil)
    }

    @Test func savedAmountsShowAfterReopeningAndForAnEarlierMonth() throws {
        let s = try Scratch()
        let earlier = Fmt.addMonths(s.month, -2)
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        s.record(earlier, ["A": 1, "B": 2, "C": 3])
        let reopened = AppModel() // the app started again on the same file
        reopened.open()
        for (month, first) in [(s.month, "$10.00"), (earlier, "$1.00")] {
            reopened.enter.load(month)
            let page = try #require(reopened.enter.page)
            #expect(page.text(page.rows[0]) == first)
            #expect(!page.isDirty && !reopened.enter.canSave && page.unfilled.isEmpty)
        }
    }

    @Test func aSavedMonthMissingAnAccountSavesACorrectionToAnother() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20])
        s.type("A", "$12.00")
        #expect(s.enter.saveBlocker == nil && s.enter.canSave)
        #expect(s.enter.save() != nil)
        #expect(try s.row("A").balanceCents == 1200 && s.row("C").balanceCents == nil)
    }

    @Test func aLedgerCorrectionShowsWithoutSwitchingMonths() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        s.type("B", "$21.00")
        s.model.change { try $0.saveLedgerEdits(s.month, [BalanceEntry(accountId: s.id("A"), cents: 1500)]) }
        let page = try #require(s.enter.page)
        #expect(page.rows.map(page.text) == ["$15.00", "$21.00", "$30.00"])
        #expect(page.rows.map { page.status($0)?.text } == ["Saved", "Edited", "Saved"])
    }

    @Test func recapturingIdenticalBalancesIsNotUnsaved() throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        try s.capture(["11-111": "$10.00", "22-222": "$20.00"])
        #expect(s.enter.page?.captures.count == 2)
        #expect(!s.enter.hasUnsavedChanges)
        try s.capture(["11-111": "$11.00", "22-222": "$20.00"])
        #expect(s.enter.hasUnsavedChanges)
        #expect(s.enter.save() != nil)
        #expect(try s.row("A").source == "scrape")
        #expect(s.history("B") == ["create"])
        #expect(s.enter.page?.captures.isEmpty == true && s.enter.results.isEmpty)
    }

    @Test func linkingAPortalAccountKeepsWhatWasTyped() throws {
        let s = try Scratch()
        try s.capture(["11-111": "$10.00", "22-222": "$20.00"])
        s.type("A", "$12.00")
        let p = try #require(s.model.profiles.first)
        let r = StagingRow(key: "k", accountId: nil, name: "New", last4: nil, owner: "Alex", parsedCents: 1, existingCents: nil,
                           priorCents: nil, status: "new", flags: [],
                           suggest: .init(institutionId: s.bank, name: "New", matchText: "33-333", owner: "Alex", taxBucket: "TFSA"))
        s.enter.register(p, r)
        let page = try #require(s.enter.page)
        #expect(page.rows.count == 4)
        #expect(page.text(page.rows.first { $0.id == s.id("A") }!) == "$12.00")
    }
}
