// The Enter balances page's rules for one month.
import Foundation
import Testing
@testable import InvestmentTrackerCore

private let rrsp = "SUNLIFE-RRSP", dcpp = "SUNLIFE-DCPP", cash = "CASH-FOR-INVESTING"

/// A ledger whose only accounts are `ids`, so a month can be complete.
private func ledger(_ ids: [String] = [rrsp, dcpp, cash]) throws -> LedgerService {
    let L = try seededLedger()
    for a in try L.listAccounts() where !ids.contains(a.id) { try L.db.run("DELETE FROM accounts WHERE id = ?", a.id) }
    return L
}
private func save(_ L: LedgerService, _ cents: [String: Int64]) throws {
    try L.saveBalances("2026-12", cents.sorted { $0.key < $1.key }.map { BalanceEntry(accountId: $0.key, cents: $0.value) })
}
private func page(_ L: LedgerService, _ month: String = "2026-12") throws -> EnterMonth { EnterMonth(try L.getMonth(month)) }
private func savedPage() throws -> (LedgerService, EnterMonth) {
    let L = try ledger()
    try save(L, [rrsp: 100000, dcpp: 200000, cash: 5000])
    return (L, try page(L))
}
private func capture(_ p: inout EnterMonth, _ cents: [String: Int64], profile: String = "p", keepingTyped: Bool = false) {
    let rows = cents.map { StagingRow(key: $0.key, accountId: $0.key, name: $0.key, last4: nil, owner: nil, parsedCents: $0.value,
                                      existingCents: nil, priorCents: nil, status: "new", flags: [], suggest: nil) }
    p.capture(Staging(month: p.month, snapshotDate: "", institutionId: 1, reader: .generic, rows: rows, missing: [], checksum: nil,
                      informationalTotalCents: nil, skippedResp: 0, warnings: []), profile: profile, keepingTyped: keepingTyped)
}
private func status(_ p: EnterMonth, _ id: String) -> EnterMonth.Status? { p.status(p.rows.first { $0.id == id }!) }
private func text(_ p: EnterMonth, _ id: String) -> String { p.text(p.rows.first { $0.id == id }!) }

// ----- a month never saved -----

@Test func aNewMonthStartsBlankAndNeedsEveryAccount() throws {
    var p = try page(ledger())
    #expect(p.rows.allSatisfy { p.text($0) == "" && p.needsBalance($0) })
    #expect(p.isBlank && !p.isDirty && !p.canSave)
    #expect(p.goalTitle == nil)
    p.type(rrsp, "$10.00"); p.type(dcpp, "0")
    #expect(p.footer == .init(kind: .missing, text: "1 account still needs a balance. Type 0 for an empty account."))
    #expect(p.saveBlocker == "1 account still needs a balance, so Dec 2026 can't be saved yet.")
    #expect(p.isDirty && !p.canSave)
    #expect(p.goalTitle == "2026 goal after saving")
    p.type(cash, "$5.")
    #expect(p.canSave && p.footer == nil && p.filledCaption == "Ready to save")
    #expect(p.totalCents == 1500)
    #expect(p.entries.typed.count == 3 && p.entries.captured.isEmpty)
}

@Test func aClearedBoxOnANewMonthIsNotFilled() throws {
    var p = try page(ledger())
    for id in [rrsp, dcpp, cash] { p.type(id, "$1.00") }
    p.type(cash, "")
    #expect(p.filledCount == 2 && p.filledCaption == "1 still to fill in")
    #expect(p.footer?.text == "1 account still needs a balance. Type 0 for an empty account.")
    #expect(!p.canSave)
    p.type(dcpp, "")
    #expect(p.footer?.text == "2 accounts still need a balance. Type 0 for an empty account.")
    p.type(rrsp, "")
    #expect(!p.isDirty) // nothing left to lose
}

@Test func aPartlyFilledMonthCountsWhatIsEnteredInsteadOfComparing() throws {
    var p = try page(ledger())
    let box = { (id: String) in p.rows.first { $0.id == id }! }
    #expect(p.enteredCaption == "0 of 3 entered")
    p.type(rrsp, "abc"); p.type(cash, "-5")
    #expect(p.isInvalid(box(rrsp)) && p.isInvalid(box(cash)) && !p.isInvalid(box(dcpp)))
    p.type(rrsp, "")
    #expect(!p.isInvalid(box(rrsp)))
    p.type(rrsp, "1"); p.type(dcpp, "2")
    #expect(p.enteredCaption == "2 of 3 entered")
    p.type(cash, "3")
    #expect(p.enteredCaption == nil)
}

// ----- a saved month -----

@Test func aSavedMonthShowsItsAmountsWithNothingToSave() throws {
    let (_, p) = try savedPage()
    #expect(text(p, rrsp) == "$1,000.00")
    #expect(p.rows.allSatisfy { p.status($0)?.text == "Saved" && p.status($0)?.warn == false && !p.needsBalance($0) })
    #expect(!p.isDirty && !p.canSave)
    #expect(p.footer == .init(kind: .saved, text: "All changes saved"))
    #expect(p.totalCents == 305000 && p.filledCount == 3 && p.filledCaption == "All saved")
    #expect(p.goalTitle == "2026 goal")
}

@Test func onlyTheEditedRowSaysEdited() throws {
    var (_, p) = try savedPage()
    p.type(rrsp, "$1,100.00")
    #expect(status(p, rrsp) == .init(text: "Edited", warn: true, help: "Not saved yet. Was $1,000.00"))
    #expect(status(p, dcpp)?.text == "Saved")
    #expect(p.footer == .init(kind: .unsaved, text: "You have unsaved changes"))
    #expect(p.canSave && p.filledCaption == "1 change to save" && p.goalTitle == "2026 goal after saving")
    #expect(p.entries.typed == [BalanceEntry(accountId: rrsp, cents: 110000)])
    p.type(dcpp, "0")
    #expect(p.filledCaption == "2 changes to save")
    p.type(dcpp, "2000"); p.type(rrsp, "$1,000") // back to what's recorded, however it's written
    #expect(!p.isDirty && p.footer?.kind == .saved)
    #expect(text(p, rrsp) == "$1,000") // the text isn't rewritten under the cursor
}

@Test func aClearedSavedBoxBlocksSavingBeforeAnythingElse() throws {
    var (_, p) = try savedPage()
    p.type(rrsp, "$1.00"); p.type(cash, "")
    #expect(p.footer == .init(kind: .problem, text: "Type an amount, or 0 for an empty account."))
    #expect(status(p, cash)?.text == "Not a number")
    #expect(p.isDirty && !p.canSave && p.saveBlocker != nil)
    p.type(cash, "0")
    #expect(p.canSave)
}

@Test func aSavedMonthMissingAnAccountStillSavesACorrection() throws {
    let L = try ledger()
    try save(L, [rrsp: 100000])
    var p = try page(L)
    #expect(p.footer == .init(kind: .missing, text: "2 accounts have no balance for Dec 2026. Type 0 for an empty account."))
    #expect(!p.isDirty && p.filledCaption == "2 still to fill in")
    #expect(p.needsBalance(p.rows.first { $0.id == cash }!) && text(p, cash) == "")
    p.type(cash, "0")
    #expect(status(p, cash) == .init(text: "Edited", warn: true, help: "Not saved yet."))
    p.type(cash, "")
    #expect(!p.isDirty) // it never had one, so clearing it is no change
    #expect(status(p, cash)?.text != "Not a number")
    p.type(rrsp, "$1.00")
    #expect(p.canSave && p.entries.typed == [BalanceEntry(accountId: rrsp, cents: 100)])
    try save(L, [dcpp: 1])
    p = try page(L)
    #expect(p.footer?.text == "1 account has no balance for Dec 2026. Type 0 for an empty account.")
}

// ----- captures -----

@Test func recapturingTheSameBalancesIsNoChange() throws {
    var (_, p) = try savedPage()
    capture(&p, [rrsp: 100000, dcpp: 200000])
    #expect(!p.isDirty && !p.canSave && p.footer?.kind == .saved)
    #expect(status(p, rrsp) == .init(text: "Captured", help: "Read from the portal: $1,000.00"))
    #expect(status(p, cash)?.text == "Saved")
    #expect(p.sources == (captured: 2, typed: 1) && p.typedCaption == "1 typed or adjusted")
}

@Test func statusOrderForCaptures() throws {
    var (_, p) = try savedPage()
    capture(&p, [rrsp: 110000, dcpp: 900000])
    #expect(status(p, rrsp) == .init(text: "Edited", warn: true, help: "Read from the portal: $1,100.00. Not saved yet. Was $1,000.00"))
    #expect(status(p, dcpp) == .init(text: "Large change", warn: true,
                                     help: "Read from the portal: $9,000.00. More than 20% different from the previous value"))
    p.type(dcpp, "")
    #expect(status(p, dcpp)?.text == "Not a number") // comes before Large change
}

@Test func capturedChangesStayCapturedAndTypedOnesAdjust() throws {
    var (L, p) = try savedPage()
    capture(&p, [rrsp: 110000, dcpp: 210000])
    p.type(dcpp, "$2,222.00") // typed over the capture
    p.type(cash, "$60.00")
    #expect(p.sources == (captured: 1, typed: 2))
    #expect(try L.saveMonth("2026-12", manual: p.entries.typed, captured: p.entries.captured).saved == 3)
    let by = Dictionary(uniqueKeysWithValues: try L.getMonth("2026-12").rows.map { ($0.id, $0) })
    #expect(by[rrsp]?.source == "scrape" && by[rrsp]?.adjusted == false)
    #expect(by[dcpp]?.source == "adjustment" && by[dcpp]?.originalCents == 210000) // what the portal showed
    #expect(by[cash]?.source == "adjustment" && by[cash]?.originalCents == 5000)
}

@Test func typingOverACaptureThatMatchedKeepsTheFirstOriginal() throws {
    let L = try savedPage().0
    try L.adjustBalance("2026-12", rrsp, 120000)
    var p = try page(L)
    capture(&p, [rrsp: 120000])
    p.type(rrsp, "$1,300.00")
    try L.saveMonth("2026-12", manual: p.entries.typed, captured: p.entries.captured)
    #expect(try L.getMonth("2026-12").rows.first { $0.id == rrsp }?.originalCents == 100000)
}

@Test func sourcesCountSavedPortalBalances() throws {
    let L = try ledger()
    try L.saveMonth("2026-12", manual: [BalanceEntry(accountId: cash, cents: 1)],
                    captured: [CapturedEntry(accountId: rrsp, parsedCents: 5, cents: 5), CapturedEntry(accountId: dcpp, parsedCents: 6, cents: 7)])
    var p = try page(L)
    #expect(p.sources == (captured: 1, typed: 2))
    p.type(rrsp, "$9.00")
    #expect(p.sources == (captured: 0, typed: 3))
    p = try page(L, "2026-11")
    capture(&p, [rrsp: 5])
    p.type(cash, "1")
    #expect(p.sources == (captured: 1, typed: 1) && p.typedCaption == "1 typed by hand")
}

@Test func portalTilesCountTheAccountsTheyRead() throws {
    let L = try ledger()
    #expect(try page(L).savedLine(reading: [rrsp, dcpp]) == "Not captured")
    try save(L, [rrsp: 1, cash: 1])
    let p = try page(L)
    #expect(p.savedLine(reading: [rrsp, dcpp]) == "1 of 2 accounts saved")
    #expect(p.savedLine(reading: [rrsp, cash]) == "2 accounts saved")
    #expect(p.savedLine(reading: [rrsp]) == "1 account saved")
    #expect(p.savedLine(reading: [dcpp]) == "Not captured")
    #expect(p.savedLine(reading: []) == "Not captured")
}

@Test func stagingAPageAgainKeepsWhatWasTypedOverIt() throws {
    var p = try page(ledger())
    capture(&p, [rrsp: 100, dcpp: 200])
    p.type(rrsp, "$7.00")
    capture(&p, [rrsp: 100, dcpp: 200, cash: 300], keepingTyped: true)
    #expect(text(p, rrsp) == "$7.00" && text(p, cash) == "$3.00")
    capture(&p, [rrsp: 100]) // a new capture does fill the box
    #expect(text(p, rrsp) == "$1.00")
}

// ----- the ledger changing underneath -----

@Test func rebasingComparesUnsavedAmountsWithTheNewBalances() throws {
    var (L, p) = try savedPage()
    p.type(rrsp, "$1,2") // mid-typing
    p.type(dcpp, "$2,000.00") // same as recorded: not an edit
    try L.saveLedgerEdits("2026-12", [BalanceEntry(accountId: rrsp, cents: 150000), BalanceEntry(accountId: dcpp, cents: 250000)])
    p.rebase(on: try L.getMonth("2026-12"))
    #expect(text(p, rrsp) == "$1,2")
    #expect(status(p, rrsp)?.help == "Not saved yet. Was $1,500.00")
    #expect(text(p, dcpp) == "$2,500.00" && status(p, dcpp)?.text == "Saved")
    #expect(p.entries.typed.map(\.accountId) == [rrsp])
}

@Test func rebasingKeepsCapturesAndClearsWhatBecameSaved() throws {
    var (L, p) = try savedPage()
    capture(&p, [rrsp: 110000, dcpp: 200000])
    try L.saveLedgerEdits("2026-12", [BalanceEntry(accountId: rrsp, cents: 110000), BalanceEntry(accountId: dcpp, cents: 210000)])
    p.rebase(on: try L.getMonth("2026-12"))
    #expect(status(p, rrsp)?.text == "Captured") // the ledger now agrees
    #expect(status(p, dcpp)?.help == "Read from the portal: $2,000.00. Not saved yet. Was $2,100.00")
}

@Test func aClosedAccountStaysInTheTotalButIsNotListed() throws {
    let L = try savedPage().0
    try L.updateAccount(cash, AccountPatch(active: false))
    let p = try page(L)
    #expect(p.rows.count == 2 && p.listedCents == 300000)
    #expect(p.totalCents == 305000) // the Ledger's total
}

// ----- the notice after a save -----

@Test func saveNoticeSentences() throws {
    let L = try savedPage().0
    let data = try L.getMonth("2026-12")
    #expect(saveNotice(data, changed: nil) == "Dec 2026 saved: 3 accounts, $3,050.00 total.")
    #expect(saveNotice(data, changed: 1) == "Dec 2026 saved: 1 balance changed, $3,050.00 total.")
    #expect(saveNotice(data, changed: 2) == "Dec 2026 saved: 2 balances changed, $3,050.00 total.")
    let one = try ledger([rrsp])
    try save(one, [rrsp: 100])
    #expect(saveNotice(try one.getMonth("2026-12"), changed: nil) == "Dec 2026 saved: 1 account, $1.00 total.")
}

// ----- accounts without a balance -----

@Test func anUnfilledAccountSaysMissingInWords() throws {
    let L = try ledger()
    var p = try page(L)
    func label(_ id: String) -> String { p.spokenLabel(p.rows.first { $0.id == id }!) }
    #expect(p.rows.allSatisfy { p.status($0) == .init(text: "Missing", warn: true) })
    #expect(label(cash) == "Balance for Cash for Investing, Joint, Cash Pool, missing")
    p.type(cash, "0")
    #expect(status(p, cash) == nil)
    #expect(label(cash) == "Balance for Cash for Investing, Joint, Cash Pool")
    p.type(cash, "") // cleared again
    #expect(status(p, cash)?.text == "Missing" && label(cash).hasSuffix(", missing"))
    // The same for an account without a balance in a saved month.
    try save(L, [rrsp: 1])
    p = try page(L)
    #expect(status(p, cash)?.text == "Missing" && label(cash).hasSuffix(", missing"))
    #expect(label(rrsp) == "Balance for Sun Life RRSP, Pat, Sun Life")
    p.type(rrsp, "") // a cleared saved balance is an error, not missing
    #expect(status(p, rrsp)?.text == "Not a number" && !label(rrsp).hasSuffix(", missing"))
}

@Test func clearingACapturedBoxOnANewMonthSaysMissing() throws {
    var p = try page(ledger())
    capture(&p, [cash: 500])
    #expect(status(p, cash)?.text == "Captured")
    p.type(cash, "")
    #expect(status(p, cash)?.text == "Missing")
}
