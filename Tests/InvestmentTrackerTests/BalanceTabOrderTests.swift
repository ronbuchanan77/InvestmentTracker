// UX-3: Tab and Return in a balance box move to the next one, Shift-Tab to the previous, and Tab from the last goes to
// Save. These press real keys in the app's window content, because the fault was in where AppKit sent the focus.
// Uses XCTest for the same reason as EnterBalancesSaveTests: it runs the app's event loop.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class BalanceTabOrderTests: XCTestCase {
    func testNineBalancesByDigitsAndTabThenCommandS() throws {
        try onPage(.enter) { app in
            let month = app.model.enter.month
            try self.startInFirstBox(app)
            for i in 1...9 {
                try self.type("\(i)00", app)
                if i < 9 { try await self.press(.tab, app) }
            }
            try await app.pressCommandS()
            await app.settle()
            XCTAssertEqual(self.saved(month, app), (1...9).map { Int64($0) * 10_000 })
        }
    }

    func testReturnAndShiftTabMoveBetweenBoxes() throws {
        for page in [SidebarItem.enter, .ledger] {
            try onPage(page) { app in
                try self.startInFirstBox(app)
                try await self.press(.return, app)
                XCTAssertEqual(self.editedBox(app), 1, "\(page): Return")
                try await self.press(.tab, app)
                XCTAssertEqual(self.editedBox(app), 2, "\(page): Tab")
                try await self.press(.backTab, app)
                XCTAssertEqual(self.editedBox(app), 1, "\(page): Shift-Tab")
                // The box's amount is selected, so typing replaces it.
                try self.type("7", app)
                XCTAssertEqual(self.boxes(app)[1].stringValue, "$7", "\(page)")
            }
        }
    }

    /// Space presses the focused button, so it saves only if Tab really left the focus on Save.
    func testTabFromTheLastBoxGoesToSave() throws {
        for page in [SidebarItem.enter, .ledger] {
            try onPage(page) { app in
                let month = app.model.enter.month
                try self.startInFirstBox(app)
                for i in 1...9 {
                    try self.type("\(i)00", app)
                    try await self.press(.tab, app)
                }
                XCTAssertNil(self.editedBox(app), "\(page): still in a box")
                try await self.press(.backTab, app)
                XCTAssertEqual(self.editedBox(app), 8, "\(page): Shift-Tab from Save")
                try await self.press(.tab, app)
                try await self.press(.space, app)
                XCTAssertEqual(self.saved(month, app), (1...9).map { Int64($0) * 10_000 }, "\(page)")
            }
        }
    }

    /// The page scrolls with the cursor, so what's being typed stays on screen.
    func testTabScrollsTheNextBoxIntoViewInAShortWindow() throws {
        for page in [SidebarItem.enter, .ledger] {
            try onPage(page) { app in
                app.window.setContentSize(NSSize(width: 1100, height: 480))
                await app.settle(1)
                try self.startInFirstBox(app)
                for i in 1...8 {
                    try await self.press(.tab, app)
                    XCTAssertEqual(self.editedBox(app), i, "\(page)")
                    guard let i = self.editedBox(app) else { return }
                    let box = self.boxes(app)[i]
                    // visibleRect can reach past the view, so only the part inside it counts.
                    XCTAssertEqual(box.visibleRect.intersection(box.bounds).height, box.bounds.height, accuracy: 1, "\(page): box \(i) is off screen")
                }
            }
        }
    }

    /// Opened in a small window, the rows further down aren't drawn yet when Tab reaches them.
    func testTabReachesEveryBoxWhenThePageOpensInASmallWindow() throws {
        try onPage(.enter, size: NSSize(width: 980, height: 640)) { app in
            let month = app.model.enter.month
            app.window.makeFirstResponder(try XCTUnwrap(self.boxes(app).first))
            for i in 1...9 {
                try self.type("\(i)00", app)
                guard i < 9 else { break }
                try await self.press(.tab, app)
                let box = try XCTUnwrap((app.window.firstResponder as? NSTextView)?.delegate as? NSTextField,
                                        "the cursor left the boxes after box \(i)")
                let table = try XCTUnwrap(app.views(NSTableView.self, in: app.window.contentView).first)
                XCTAssertEqual(table.row(for: box), i, "Tab didn't move on from box \(i)")
                XCTAssertEqual(box.visibleRect.intersection(box.bounds).height, box.bounds.height, accuracy: 1, "box \(i) is off screen")
            }
            try await app.pressCommandS()
            await app.settle()
            XCTAssertEqual(self.saved(month, app), (1...9).map { Int64($0) * 10_000 })
        }
    }

    // ----- driving the page -----

    private enum Key { case tab, backTab, `return`, space }

    private func press(_ key: Key, _ app: TestApp) async throws {
        let (chars, code, flags): (String, UInt16, NSEvent.ModifierFlags) = switch key {
        case .tab: ("\t", 48, [])
        case .backTab: ("\u{19}", 48, .shift)
        case .return: ("\r", 36, [])
        case .space: (" ", 49, [])
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let e = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: app.window.windowNumber, context: nil, characters: chars,
                                                  charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
            app.window.sendEvent(e)
        }
        await app.settle()
    }

    /// The balance boxes, top to bottom.
    private func boxes(_ app: TestApp) -> [NSTextField] {
        app.views(SelectingTextField.self, in: app.window.contentView)
            .sorted { $0.convert(NSPoint.zero, to: nil).y > $1.convert(NSPoint.zero, to: nil).y }
    }

    /// Which box holds the cursor.
    private func editedBox(_ app: TestApp) -> Int? { boxes(app).firstIndex { $0.currentEditor() != nil } }

    private func startInFirstBox(_ app: TestApp) throws {
        XCTAssertEqual(boxes(app).count, 9)
        app.window.makeFirstResponder(try XCTUnwrap(boxes(app).first))
    }

    private func type(_ s: String, _ app: TestApp) throws {
        let editor = try XCTUnwrap(app.window.firstResponder as? NSTextView, "the cursor isn't in a box")
        for c in s { editor.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }

    private func saved(_ month: String, _ app: TestApp) -> [Int64?] {
        app.model.month(month)?.rows.map(\.balanceCents) ?? []
    }

    /// Shows `page` with nine accounts. The Ledger lists a month only once it's recorded, so there each starts at $1.
    private func onPage(_ page: SidebarItem, size: NSSize? = nil,
                        _ body: @escaping @MainActor (TestApp) async throws -> Void) throws {
        let app = try TestApp()
        if let size { app.window.setContentSize(size) }
        app.model.change { L in
            let owner = try XCTUnwrap(app.model.owners.first).id
            let bank = try XCTUnwrap(app.model.accounts.first).institutionId
            for n in 4...9 {
                _ = try L.createAccount(NewAccount(institutionId: bank, ownerId: owner, name: "Extra \(n)", matchText: "Extra \(n)"))
            }
        }
        if page == .ledger {
            let month = app.model.enter.month
            app.model.change { try $0.saveMonth(month, manual: app.model.accounts.map { BalanceEntry(accountId: $0.id, cents: 100) }) }
            app.model.ledgerMonth = month
        }
        var result: Result<Void, Error>?
        Task {
            do {
                await app.show(page)
                await app.settle()
                try await body(app)
                result = .success(())
            } catch { result = .failure(error) }
            app.close()
            NSApp.stop(nil) // takes effect at the next event
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        NSApp.run()
        try XCTUnwrap(result).get()
    }
}
