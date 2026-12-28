// Setup Assistant, Owners step: Return in a name box adds the name and stays, and Continue adds a typed name.
// Uses XCTest for the same reason as EnterBalancesSaveTests: it runs the app's event loop.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class SetupReturnKeyTests: XCTestCase {
    private let nameBox = "Name, e.g. Alex"
    private let statementBox = "Name on statements (optional)"

    func testReturnAfterANameAddsItAndStays() throws {
        try onOwnersStep { app in
            try await self.type("Sam", in: self.nameBox, app)
            try await self.pressReturn(app)
            XCTAssertEqual(app.model.owners.map(\.name).sorted(), ["Pat", "Sam"])
            XCTAssertNotNil(self.field(self.nameBox, app), "Return left the owners step")
            XCTAssertEqual(self.field(self.nameBox, app)?.stringValue, "")

            // With the boxes empty again, Return continues.
            try await self.pressReturn(app)
            XCTAssertNil(self.field(self.nameBox, app), "Return didn't continue")
        }
    }

    func testReturnInTheStatementBoxAddsBothAndStays() throws {
        try onOwnersStep { app in
            try await self.type("Sam", in: self.nameBox, app)
            try await self.type("SAM SMITH", in: self.statementBox, app)
            try await self.pressReturn(app)
            XCTAssertEqual(app.model.owners.first { $0.name == "Sam" }?.fullName, "SAM SMITH")
            XCTAssertNotNil(self.field(self.nameBox, app), "Return left the owners step")
        }
    }

    func testReturnWithOnlyAStatementNameStays() throws {
        try onOwnersStep { app in
            try await self.type("SAM SMITH", in: self.statementBox, app)
            try await self.pressReturn(app)
            XCTAssertNotNil(self.field(self.statementBox, app), "Return left the owners step")
            XCTAssertEqual(self.field(self.statementBox, app)?.stringValue, "SAM SMITH")
        }
    }

    func testContinueAddsATypedName() throws {
        try onOwnersStep { app in
            try await self.type("Sam", in: self.nameBox, app)
            try await app.press(["Continue"])
            await app.settle()
            XCTAssertEqual(app.model.owners.map(\.name).sorted(), ["Pat", "Sam"])
            XCTAssertNil(self.field(self.nameBox, app), "Continue didn't continue")
        }
    }

    func testContinueStaysWhenTheTypedNameCannotBeAdded() throws {
        try onOwnersStep { app in
            try await self.type("Pat", in: self.nameBox, app) // already an owner
            try await app.press(["Continue"])
            await app.settle()
            XCTAssertNotNil(app.model.errorMessage)
            XCTAssertNotNil(self.field(self.nameBox, app), "Continue left the step and dropped the name")
        }
    }

    private func field(_ placeholder: String, _ app: TestApp) -> NSTextField? {
        app.views(NSTextField.self, in: app.window.contentView).first { $0.placeholderString == placeholder }
    }

    private func type(_ s: String, in placeholder: String, _ app: TestApp) async throws {
        app.window.makeFirstResponder(try XCTUnwrap(field(placeholder, app), placeholder))
        let editor = try XCTUnwrap(app.window.firstResponder as? NSTextView)
        editor.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0))
        await app.settle()
    }

    /// A Return key press, handled in the app's order: key equivalents (the default button) first, then the cursor's box.
    private func pressReturn(_ app: TestApp) async throws {
        let e = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: app.window.windowNumber, context: nil, characters: "\r",
                                              charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        if !app.window.performKeyEquivalent(with: e) { app.window.sendEvent(e) }
        await app.settle()
    }

    /// Shows the assistant on its Owners step, with one owner, "Pat", already added.
    private func onOwnersStep(_ body: @escaping @MainActor (TestApp) async throws -> Void) throws {
        let app = try TestApp()
        var result: Result<Void, Error>?
        Task {
            do {
                app.window.contentView = NSHostingView(rootView: SetupAssistant().environment(app.model))
                app.window.orderBack(nil)
                app.window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
                await app.settle()
                try await app.press(["Get Started"])
                await app.settle()
                XCTAssertNotNil(self.field(self.nameBox, app), "not on the owners step")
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
