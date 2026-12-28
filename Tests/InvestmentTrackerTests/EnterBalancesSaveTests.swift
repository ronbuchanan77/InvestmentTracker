// Issue #1: saving or discarding with the cursor still in a balance box must leave nothing unsaved. These drive the
// app's real window content (on a temporary ledger), because the fault is in how the box, the page and the save interact.
// They use XCTest, not Swift Testing: AppKit stops the main run loop when it posts an event, which ends a Swift Testing
// run early and reports success.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class EnterBalancesSaveTests: XCTestCase {
    enum Kind: CaseIterable { case newMonth, replacedMonth, capturedPlusTyped }

    func testSaveByButton() throws { try checkSave { try await $0.pressSave() } }
    func testSaveByCommandS() throws { try checkSave { try await $0.pressCommandS() } }
    func testSaveWhenLeavingThePage() throws {
        try checkSave { $0.model.section = .accounts; try await $0.answer("Save") }
    }
    func testSaveWhenChangingMonth() throws {
        try checkSave { try await $0.pressPreviousMonth(); try await $0.answer("Save") }
    }
    func testSaveWhenClosingTheWindow() throws {
        try checkSave {
            $0.window.performClose(nil)
            try await $0.answer("Save")
            await $0.settle()
            XCTAssertNil($0.window.attachedSheet, "asked again")
        }
    }
    func testSaveWhenQuitting() throws { // what AppDelegate.applicationShouldTerminate does
        try checkSave {
            var quits: Bool?
            $0.model.confirmLeaving($0.model.pagesWithUnsavedEdits) { quits = $0 }
            try await $0.answer("Save")
            XCTAssertEqual(quits, true)
        }
    }

    func testDiscardWhenLeavingThePage() throws {
        try checkDiscard { $0.model.section = .accounts }
    }
    func testDiscardWhenChangingMonth() throws { try checkDiscard { try await $0.pressPreviousMonth() } }
    func testDiscardWhenClosingTheWindow() throws { try checkDiscard { $0.window.performClose(nil) } }

    func testRevertKeepsTheSavedAmount() throws {
        for editing in [0, 2] {
            try inRunningApp { app in
                let month = app.model.enter.month
                app.model.change { try $0.saveMonth(month, manual: app.ids.map { BalanceEntry(accountId: $0, cents: 100) }) }
                await app.showEnter()
                try await app.type("1234", inBox: editing)
                XCTAssertTrue(app.model.enter.hasUnsavedChanges)
                try await app.pressRevert()
                await app.settle()
                XCTAssertFalse(app.model.enter.hasUnsavedChanges, "box \(editing)")
                let shown = try await app.box(editing).stringValue
                XCTAssertEqual(shown, "$1.00", "box \(editing)")
                XCTAssertEqual(app.saved(month), [100, 100, 100])
            }
        }
    }

    /// UX-4: "-500" used to become $500, and "1.234,56" about $1.23.
    func testPastedTextThatIsNotABalanceIsKeptAndSavesNothing() throws {
        for (pasted, badge) in [("-500", "Negative"), ("1.234,56", "Not a number")] {
            for isSavedMonth in [false, true] {
                try inRunningApp { app in
                    let month = app.model.enter.month
                    if isSavedMonth {
                        app.model.change { try $0.saveMonth(month, manual: app.ids.map { BalanceEntry(accountId: $0, cents: 100) }) }
                    }
                    await app.showEnter()
                    try await app.type("20", inBox: 1)
                    try await app.type("30", inBox: 2)
                    try await app.paste(pasted, inBox: 0)
                    app.window.makeFirstResponder(nil) // leaving the box must not tidy it into an amount either
                    await app.settle()

                    let what = "\(pasted), saved month \(isSavedMonth)"
                    let shown = try await app.box(0).stringValue
                    XCTAssertEqual(shown, pasted, what)
                    let page = try XCTUnwrap(app.model.enter.page)
                    XCTAssertEqual(page.status(page.rows[0])?.text, badge, what)
                    if pasted == "-500" {
                        XCTAssertEqual(page.footer?.text, "Balances can't be negative. Type 0 for an empty account.", what)
                    }
                    XCTAssertFalse(app.model.enter.canSave, what)
                    XCTAssertNil(app.model.enter.save(), what)
                    XCTAssertEqual(app.saved(month), isSavedMonth ? [100, 100, 100] : [nil, nil, nil], what)
                }
            }
        }
    }

    // UX-10: empty boxes read as a red "$0.00", and a partly filled month showed a large drop and goal percentage.
    func testAPartlyFilledMonthShowsNoZeroesOrDrop() throws {
        try inRunningApp { app in
            let month = app.model.enter.month
            app.model.change { L in
                try L.saveMonth(Fmt.addMonths(month, -1), manual: app.ids.map { BalanceEntry(accountId: $0, cents: 100_000) })
                try L.saveGoal(year: Int(month.prefix(4))!, cents: 1_000_000)
            }
            await app.showEnter()
            for i in 0..<3 {
                let box = try await app.box(i)
                XCTAssertEqual(box.stringValue, "", "box \(i)")
                XCTAssertEqual(box.placeholderString, "Enter balance", "box \(i)")
                XCTAssertEqual(box.textColor, .labelColor, "box \(i) is red")
            }
            var shown = app.shownText()
            XCTAssertFalse(shown.contains("$0.00"), shown)
            XCTAssertFalse(shown.contains("%"), shown)
            XCTAssertTrue(shown.contains("0 of 3 entered"), shown)

            try await app.type("10", inBox: 0)
            await app.settle()
            shown = app.shownText()
            XCTAssertTrue(shown.contains("1 of 3 entered"), shown)
            XCTAssertFalse(shown.contains("%"), shown)
            XCTAssertFalse(shown.contains("to go"), shown)

            try await app.paste("abc", inBox: 1)
            await app.settle()
            let invalid = try await app.box(1)
            XCTAssertNotEqual(invalid.textColor, .labelColor, "invalid text isn't red")

            try await app.paste("20", inBox: 1)
            try await app.type("30", inBox: 2)
            await app.settle()
            shown = app.shownText()
            XCTAssertFalse(shown.contains("of 3 entered"), shown)
            XCTAssertTrue(shown.contains("%"), shown)
            XCTAssertTrue(shown.contains("to go"), shown)
        }
    }

    func testLeavingAnUntouchedBoxDoesNotMarkItEntered() throws {
        try inRunningApp { app in
            await app.showEnter()
            app.window.makeFirstResponder(try await app.box(0))
            XCTAssertTrue(app.isEditing)
            app.window.makeFirstResponder(nil)
            XCTAssertFalse(app.isEditing)
            XCTAssertFalse(app.model.enter.hasUnsavedChanges)
        }
    }

    func testCancelKeepsTheCursorAndTheAmount() throws {
        try inRunningApp { app in
            await app.showEnter()
            try await app.type("1234.5", inBox: 0)
            app.model.section = .accounts
            try await app.answer("Cancel")
            await app.settle()
            XCTAssertTrue(app.isEditing)
            XCTAssertEqual(app.model.section, .enter)
            XCTAssertEqual(app.model.enter.page?.drafts[app.ids[0]], "$1,234.5")
        }
    }

    /// UX-1: a half-entered month can be left or quit without losing what was typed, and without being asked twice.
    func testKeepForLaterKeepsAHalfEnteredMonthThroughQuitting() throws {
        try inRunningApp { app in
            let month = app.model.enter.month
            await app.showEnter()
            try await app.type("10", inBox: 0)
            app.window.performClose(nil)
            try await app.answer("Keep for Later")
            await app.settle()
            app.window.performClose(nil)
            await app.settle()
            XCTAssertNil(app.window.attachedSheet, "asked again")
            XCTAssertFalse(app.window.isVisible, "the window didn't close")
            // The app delegate then quits: nothing is left to ask about.
            var quits: Bool?
            app.model.confirmLeaving(app.model.pagesWithUnsavedEdits) { quits = $0 }
            XCTAssertEqual(quits, true)
            XCTAssertEqual(app.saved(month), [nil, nil, nil])

            let reopened = AppModel()
            reopened.open()
            reopened.enter.loadIfNeeded()
            XCTAssertEqual(reopened.enter.page?.drafts[app.ids[0]], "$10.00")
        }
    }

    // UX-12: the Dashboard's "Enter <month> balances" button opens the month it names.
    func testDashboardButtonOpensTheMonthItNames() throws {
        try inRunningApp { app in
            let next = app.recordUpToTwoMonthsAgo()
            await app.show(.dashboard)
            try await app.pressEnter(next)
            await app.settle()
            XCTAssertEqual(app.model.section, .enter)
            XCTAssertEqual(app.model.enter.month, next)
            XCTAssertEqual(app.model.enter.page?.month, next)
        }
    }

    /// A portal capture can leave unsaved amounts for another month while the Dashboard is showing.
    func testDashboardButtonAsksBeforeDroppingAnotherMonthsAmounts() throws {
        try inRunningApp { app in
            let next = app.recordUpToTwoMonthsAgo(), current = Fmt.currentMonth()
            await app.show(.dashboard)
            app.model.enter.loadIfNeeded()
            app.model.enter.setValue(app.ids[0], "$5.00")

            try await app.pressEnter(next)
            try await app.answer("Cancel")
            XCTAssertEqual(app.model.section, .dashboard)
            XCTAssertEqual(app.model.enter.month, current)
            XCTAssertEqual(app.model.enter.page?.drafts[app.ids[0]], "$5.00")

            try await app.pressEnter(next)
            try await app.answer("Discard Changes")
            await app.settle()
            XCTAssertEqual(app.model.section, .enter)
            XCTAssertEqual(app.model.enter.month, next)
        }
    }

    func testDashboardButtonKeepsUnsavedAmountsForTheSameMonth() throws {
        try inRunningApp { app in
            let next = app.recordUpToTwoMonthsAgo()
            await app.show(.dashboard)
            app.model.enter.load(next)
            app.model.enter.setValue(app.ids[0], "$5.00")
            try await app.pressEnter(next)
            await app.settle()
            XCTAssertNil(app.window.attachedSheet)
            XCTAssertEqual(app.model.section, .enter)
            XCTAssertEqual(app.model.enter.page?.drafts[app.ids[0]], "$5.00")
        }
    }

    /// Fills in the month, ending with the cursor in the first or last box, then saves with `save`.
    private func checkSave(_ save: @escaping @MainActor (TestApp) async throws -> Void) throws {
        for kind in Kind.allCases {
            for editing in [0, 2] {
                try inRunningApp { app in
                    let month = app.model.enter.month
                    if kind == .replacedMonth {
                        app.model.change { try $0.saveMonth(month, manual: app.ids.map { BalanceEntry(accountId: $0, cents: 100) }) }
                    }
                    await app.showEnter()
                    // Whole dollars: leaving the box adds the cents, and it's that change that was written back.
                    var expected: [Int64] = [111_100, 222_200, 333_300]
                    var toType = [0, 1, 2].filter { $0 != editing } + [editing]
                    if kind == .capturedPlusTyped {
                        try await app.capture(cents: 987_654)
                        expected[1] = 987_654
                        toType.removeAll { $0 == 1 }
                    }
                    for i in toType { try await app.type("\(expected[i] / 100)", inBox: i) }
                    XCTAssertTrue(app.isEditing)

                    try await save(app)
                    await app.settle()

                    XCTAssertEqual(app.saved(month), expected, "\(kind), box \(editing)")
                    XCTAssertFalse(app.model.enter.hasUnsavedChanges, "\(kind), box \(editing)")
                }
            }
        }
    }

    /// Types in the first or last box, then leaves with `leave` and answers Discard Changes.
    private func checkDiscard(_ leave: @escaping @MainActor (TestApp) async throws -> Void) throws {
        for editing in [0, 2] {
            try inRunningApp { app in
                let month = app.model.enter.month
                await app.showEnter()
                try await app.type("1234", inBox: editing)
                try await leave(app)
                try await app.answer("Discard Changes")
                await app.settle()
                XCTAssertEqual(app.saved(month), [nil, nil, nil])
                XCTAssertFalse(app.model.enter.hasUnsavedChanges, "box \(editing)")
            }
        }
    }

    /// Runs `body` while the app's event loop runs, as it does for a user: events, SwiftUI updates and sheets all work.
    private func inRunningApp(_ body: @escaping @MainActor (TestApp) async throws -> Void) throws {
        let app = try TestApp()
        var result: Result<Void, Error>?
        Task {
            do { try await body(app); result = .success(()) } catch { result = .failure(error) }
            app.close()
            NSApp.stop(nil) // takes effect at the next event
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        NSApp.run()
        try XCTUnwrap(result).get()
    }
}

/// The app's window content on its own new ledger in a temporary folder: three accounts, the middle one at an
/// institution with a portal. Its window is transparent and off every screen, so the tests can run while the Mac is in use.
@MainActor
final class TestApp {
    struct Missing: Error { let what: String }

    let model = AppModel()
    let window: NSWindow
    private(set) var ids: [String] = []
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("InvestmentTrackerTests-\(UUID().uuidString)")

    init() throws {
        // SwiftUI describes its buttons only once something like VoiceOver asks for it.
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
        NSApplication.shared.setActivationPolicy(.prohibited) // never takes over from the app in use
        window = QuietWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 1000), styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        // Never the real ledger: stop unless the app now looks in the temporary folder.
        setenv("INVESTMENT_TRACKER_DATA_DIR", dir.path, 1)
        guard LedgerLocation.ledgerFile.path.hasPrefix(dir.path) else { throw Missing(what: "the temporary ledger folder") }
        model.open()
        model.change { L in
            let owner = try L.createOwner(name: "Pat").id
            let bank = try L.createInstitution(name: "Bank").id
            let portal = try L.createInstitution(name: "Portal", portalURL: "https://portal.example/").id
            for (inst, name) in [(bank, "First"), (portal, "Middle"), (bank, "Last")] {
                _ = try L.createAccount(NewAccount(institutionId: inst, ownerId: owner, name: name, matchText: name))
            }
        }
        guard model.accounts.count == 3 else { throw Missing(what: "the accounts") }
        ids = ["First", "Middle", "Last"].compactMap { n in model.accounts.first { $0.name == n }?.id }
    }

    func close() {
        window.contentView = nil
        window.close()
        try? FileManager.default.removeItem(at: dir)
    }

    func showEnter() async { await show(.enter) }

    func show(_ section: SidebarItem) async {
        model.shownSection = section
        window.contentView = NSHostingView(rootView: ContentView().environment(model).background(WindowCloseGuard(model: model)))
        window.orderBack(nil)
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        // Without a window that is ordered in, a question would open on screen on its own.
        precondition(window.isVisible, "the test window isn't ordered in")
        await settle()
    }

    /// Lets SwiftUI and AppKit catch up.
    func settle(_ seconds: Double = 0.3) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func wait<T>(for what: String, _ find: () -> T?) async throws -> T {
        for _ in 0..<50 {
            if let found = find() { return found }
            await settle(0.1)
        }
        throw Missing(what: what)
    }

    func views<V: NSView>(_ type: V.Type, in v: NSView?) -> [V] {
        guard let v else { return [] }
        return ((v as? V).map { [$0] } ?? []) + v.subviews.flatMap { views(type, in: $0) }
    }

    /// Everything on the page that VoiceOver can read, one item per line.
    func shownText() -> String {
        var out: [String] = []
        func walk(_ element: Any?) {
            guard let o = element as AnyObject? else { return }
            if let label = o.accessibilityLabel?() ?? nil { out.append(label) }
            // By selector: several types declare accessibilityValue, so Swift can't pick one on AnyObject.
            let value = NSSelectorFromString("accessibilityValue")
            if let n = o as? NSObject, n.responds(to: value), let v = n.perform(value)?.takeUnretainedValue() as? String { out.append(v) }
            for child in (o.accessibilityChildren?() ?? nil) ?? [] { walk(child) }
        }
        walk(window.contentView)
        return out.joined(separator: "\n")
    }

    /// The balance boxes, top to bottom.
    func box(_ i: Int) async throws -> NSTextField {
        try await wait(for: "balance boxes") {
            let all = views(SelectingTextField.self, in: window.contentView)
                .sorted { $0.convert(NSPoint.zero, to: nil).y > $1.convert(NSPoint.zero, to: nil).y }
            return all.count == 3 ? all[i] : nil
        }
    }

    var isEditing: Bool { (window.firstResponder as? NSTextView)?.isFieldEditor == true }

    func type(_ s: String, inBox i: Int) async throws {
        window.makeFirstResponder(try await box(i))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        for c in s { editor.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    /// Replaces the box's text in one insertion, as a paste does.
    func paste(_ s: String, inBox i: Int) async throws {
        window.makeFirstResponder(try await box(i))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(s, replacementRange: editor.selectedRange())
    }

    func capture(cents: Int64) async throws {
        let p = try XCTUnwrap(model.profiles.first)
        let page = PagePayload(text: "Middle \(Fmt.money(cents))")
        model.portal.onStable?(p, page, model.parse(p, page))
        await settle()
    }

    /// The month's balances in the ledger, in the page's order.
    func saved(_ month: String) -> [Int64?] {
        let rows = model.month(month)?.rows ?? []
        return ids.map { id in rows.first { $0.id == id }?.balanceCents }
    }

    func pressSave() async throws {
        let month = Fmt.monthLabel(model.enter.month)
        try await press(["Save \(month)", "Save Changes"])
    }

    /// Makes the latest recorded month two months back. Returns the one after it, which isn't the current month.
    func recordUpToTwoMonthsAgo() -> String {
        let latest = Fmt.addMonths(Fmt.currentMonth(), -2)
        model.change { try $0.saveMonth(latest, manual: ids.map { BalanceEntry(accountId: $0, cents: 100) }) }
        return Fmt.addMonths(latest, 1)
    }

    /// The Dashboard's button for `month`.
    func pressEnter(_ month: String) async throws { try await press(["Enter \(Fmt.monthLabel(month)) balances"]) }

    func pressRevert() async throws { try await press(["Revert"]) }

    func pressPreviousMonth() async throws { try await press(["Back", "Previous month"]) }

    /// Presses a button on the page, found by any of these titles, the way VoiceOver does. Not with mouse events:
    /// those don't reach the page while the screen is locked.
    func press(_ titles: [String]) async throws {
        await settle()
        let button = try await wait(for: "the \(titles[0]) button") { accessibilityElement(titled: titles, in: window.contentView) }
        XCTAssertEqual(button.accessibilityPerformPress?(), true, "pressing \(titles[0])")
    }

    /// The button with one of these titles. SwiftUI's buttons aren't views, but VoiceOver sees them.
    private func accessibilityElement(titled titles: [String], in element: Any?) -> AnyObject? {
        guard let o = element as AnyObject? else { return nil }
        if let label = o.accessibilityLabel?() ?? nil, titles.contains(label) { return o }
        for child in (o.accessibilityChildren?() ?? nil) ?? [] {
            if let found = accessibilityElement(titled: titles, in: child) { return found }
        }
        return nil
    }

    func pressCommandS() async throws {
        await settle()
        let e = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, characters: "s",
                                              charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        // Straight to the window: the app passes key presses only to the key window, and a test's window may not be it.
        // The leftover from issue #1 doesn't show this way, only with a real key press; testSaveByButton shows it.
        XCTAssertTrue(window.performKeyEquivalent(with: e))
    }

    /// Clicks a button of the Save / Discard Changes / Cancel question.
    func answer(_ title: String) async throws {
        let button = try await wait(for: "the \(title) button") {
            views(NSButton.self, in: window.attachedSheet?.contentView).first { $0.title == title }
        }
        button.performClick(nil)
        _ = try await wait(for: "the question to close") { window.attachedSheet == nil ? true : nil }
    }
}
