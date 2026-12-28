// An edit typed into a row on the Accounts page is kept when the page is left or the app quits without pressing
// Return. These show the app's real window content, hidden, and pause between steps as a person does.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class InRowEditTests: XCTestCase {
    func testAliasIsKeptWhenLeavingThePage() throws {
        try inWindow { s, w in
            try await self.type("Rainy day", into: "None", in: w)
            s.model.section = .dashboard
            await self.pause()
            XCTAssertEqual(s.model.accounts.first { $0.id == s.id("A") }?.alias, "Rainy day")
            XCTAssertNotNil(s.model.fieldSavedAt, "nothing said it was saved")
            s.model.section = .accounts
            await self.pause()
            XCTAssertTrue(self.fields(in: w.contentView).contains { $0.stringValue == "Rainy day" })
        }
    }

    func testAliasIsKeptWhenQuitting() throws {
        try inWindow { s, w in
            try await self.type("Rainy day", into: "None", in: w)
            let delegate = AppDelegate()
            delegate.model = s.model
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
            // No pause: the app is gone as soon as this returns.
            XCTAssertEqual(try s.model.ledger?.listAccounts().first { $0.id == s.id("A") }?.alias, "Rainy day")
        }
    }

    /// A box nobody typed in must not write anything when it goes, or it could undo a change made elsewhere.
    func testLeavingWithoutTypingSavesNothing() throws {
        try inWindow { s, w in
            let field = try XCTUnwrap(self.fields(in: w.contentView).first { $0.placeholderString == "None" })
            w.makeFirstResponder(field)
            await self.pause()
            s.model.change { try $0.updateAccount(s.id("A"), AccountPatch(alias: "From the sheet")) }
            await self.pause()
            s.model.section = .dashboard
            await self.pause()
            XCTAssertEqual(s.model.accounts.first { $0.id == s.id("A") }?.alias, "From the sheet")
            XCTAssertNil(s.model.fieldSavedAt)
        }
    }

    private func pause() async { try? await Task.sleep(for: .milliseconds(700)) }

    private func fields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap { fields(in: $0) }
    }

    /// Types into the first row's box with that placeholder and leaves the cursor there.
    private func type(_ text: String, into placeholder: String, in window: NSWindow) async throws {
        let field = try XCTUnwrap(fields(in: window.contentView).first { $0.placeholderString == placeholder })
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        (field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        await pause()
        XCTAssertNotNil(field.currentEditor(), "the cursor left the box")
    }

    /// Shows the Accounts page in a hidden window while the app's event loop runs, so SwiftUI updates as for a user.
    private func inWindow(_ body: @escaping @MainActor (Scratch, NSWindow) async throws -> Void) throws {
        let s = try Scratch()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let window = QuietWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 1000),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        var result: Result<Void, Error>?
        Task {
            do {
                s.model.section = .accounts
                window.contentView = NSHostingView(rootView: ContentView().environment(s.model)
                    .background(WindowCloseGuard(model: s.model)))
                window.orderBack(nil)
                window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
                await self.pause()
                try await body(s, window)
                result = .success(())
            } catch { result = .failure(error) }
            window.contentView = nil
            window.close()
            NSApp.stop(nil) // takes effect at the next event
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        NSApp.run()
        try XCTUnwrap(result).get()
    }
}
