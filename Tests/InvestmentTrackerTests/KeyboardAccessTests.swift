// UX-15: what needed a mouse can be reached as VoiceOver reaches it. XCTest, as for EnterBalancesSaveTests: it runs
// the app's event loop.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class KeyboardAccessTests: XCTestCase {
    func testAStatusBadgeIsAButtonThatShowsItsExplanation() throws {
        try inRunningApp { app in
            let month = app.model.enter.month
            app.model.change { try $0.saveMonth(month, manual: app.ids.map { BalanceEntry(accountId: $0, cents: 100) }) }
            app.model.enter.load(month)
            app.model.enter.setValue(app.ids[0], "$5.00")
            await app.showEnter()
            let before = NSApp.windows.filter(\.isVisible).count
            let badge = try XCTUnwrap(self.elements(app.window.contentView).first { self.words($0).contains("Edited, First, Pat, Bank") },
                                      "no badge button: \(self.spoken(app.window.contentView))")
            XCTAssertEqual((badge as AnyObject).accessibilityPerformPress?(), true)
            await app.settle()
            XCTAssertEqual(NSApp.windows.filter(\.isVisible).count, before + 1, "no popover")
        }
    }

    func testTheDashboardOffersTheBreakdownPickerAndSpeaksItsChart() throws {
        try inRunningApp { app in
            _ = app.recordUpToTwoMonthsAgo()
            let latest = Fmt.addMonths(Fmt.currentMonth(), -1)
            app.model.change { try $0.saveMonth(latest, manual: app.ids.map { BalanceEntry(accountId: $0, cents: 101) }) }
            UserDefaults.standard.set("Net worth", forKey: "dashboardTab")
            await app.show(.dashboard)
            await app.settle(1)
            let spoken = self.spoken(app.window.contentView)
            XCTAssertTrue(spoken.contains { $0.contains("Show breakdown for") }, "no picker: \(spoken)")
            XCTAssertTrue(spoken.contains { $0.contains("up $0.03 (1.00%) from last month") }, "chart not spoken: \(spoken)")
        }
    }

    func testEachAccountRowHasAReorderHandle() throws {
        try inRunningApp { app in
            UserDefaults.standard.set("Accounts", forKey: "accountsTab")
            await app.show(.accounts)
            await app.settle(1)
            let spoken = self.spoken(app.window.contentView)
            for name in ["First, Pat, Bank", "Middle, Pat, Portal", "Last, Pat, Bank"] {
                XCTAssertTrue(spoken.contains("Reorder \(name)"), "no handle for \(name): \(spoken)")
            }
            // A menu would take the mouse-down that starts the row's drag.
            XCTAssertTrue(app.views(NSPopUpButton.self, in: app.window.contentView).allSatisfy { !($0.pullsDown) })
        }
    }

    func testEachAccountRowOffersMoveUpAndMoveDownAsActions() throws {
        try inRunningApp { app in
            UserDefaults.standard.set("Accounts", forKey: "accountsTab")
            await app.show(.accounts)
            await app.settle(1)
            XCTAssertEqual(self.actions("First", in: app), ["Move Down"])
            XCTAssertEqual(self.actions("Middle", in: app), ["Move Down", "Move Up"])
            XCTAssertEqual(self.actions("Last", in: app), ["Move Up"])

            try self.perform("Move Down", on: "First", in: app)
            await app.settle(1)
            XCTAssertEqual(app.model.accounts.map(\.name), ["Middle", "First", "Last"])
            try self.perform("Move Up", on: "Last", in: app)
            await app.settle(1)
            XCTAssertEqual(app.model.accounts.map(\.name), ["Middle", "Last", "First"])
        }
    }

    func testEachAccountRowsContextMenuHasMoveUpAndMoveDown() throws {
        try inRunningApp { app in
            UserDefaults.standard.set("Accounts", forKey: "accountsTab")
            await app.show(.accounts)
            await app.settle(1)
            let table = try XCTUnwrap(app.views(NSTableView.self, in: app.window.contentView).first)
            let offered = try (0..<table.numberOfRows).map { row in
                let r = table.rect(ofRow: row)
                let click = try XCTUnwrap(NSEvent.mouseEvent(
                    with: .rightMouseDown, location: table.convert(NSPoint(x: r.minX + 8, y: r.midY), to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: app.window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
                let menu = try XCTUnwrap(table.menu(for: click)) // built, not shown
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                return menu.items.filter(\.isEnabled).map(\.title)
            }
            XCTAssertEqual(offered, [["Move Down"], ["Move Up", "Move Down"], ["Move Up"]])
        }
    }

    func testABlankMonthShowsNoZeroTotal() throws {
        try inRunningApp { app in
            await app.showEnter()
            await app.settle(1)
            let spoken = self.spoken(app.window.contentView)
            XCTAssertTrue(spoken.contains { $0.contains("0 of 3 entered") || $0.contains("0 of 3") }, "no cards: \(spoken)")
            XCTAssertFalse(spoken.contains("$0"), "\(spoken)")
        }
    }

    /// The custom actions VoiceOver is offered on an account row's reorder handle.
    private func customActions(_ account: String, in app: TestApp) -> [NSAccessibilityCustomAction] {
        for o in elements(app.window.contentView) where words(o).contains(where: { $0.hasPrefix("Reorder \(account), Pat, ") }) {
            let found = (o as AnyObject).accessibilityCustomActions?() ?? nil
            if let found, !found.isEmpty { return found }
        }
        return []
    }

    private func actions(_ account: String, in app: TestApp) -> [String] { customActions(account, in: app).map(\.name).sorted() }

    private func perform(_ name: String, on account: String, in app: TestApp) throws {
        let action = try XCTUnwrap(customActions(account, in: app).first { $0.name == name }, "no \(name) on \(account)")
        if let handler = action.handler {
            XCTAssertTrue(handler())
        } else {
            _ = (action.target as? NSObject)?.perform(try XCTUnwrap(action.selector), with: action)
        }
    }

    /// Everything VoiceOver could reach in the window. A table's cells hang off its views, not the window's tree.
    private func elements(_ element: Any?) -> [NSObject] {
        guard let o = element as? NSObject else { return [] }
        var kids: [Any] = (o as? NSView)?.subviews ?? []
        if o.responds(to: NSSelectorFromString("accessibilityChildren")),
           let more = o.perform(NSSelectorFromString("accessibilityChildren"))?.takeUnretainedValue() as? [Any] {
            kids += more
        }
        return [o] + kids.flatMap { elements($0) }
    }

    private func words(_ o: NSObject) -> [String] {
        ["accessibilityLabel", "accessibilityValue", "accessibilityTitle"].compactMap { name in
            guard o.responds(to: NSSelectorFromString(name)),
                  let s = o.perform(NSSelectorFromString(name))?.takeUnretainedValue() as? String, !s.isEmpty else { return nil }
            return s
        }
    }

    private func spoken(_ element: Any?) -> [String] { elements(element).flatMap(words) }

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
