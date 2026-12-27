// Leaving a page with the cursor still in a box: a discarded or saved amount must not come back when the box closes.
// These show the app's real window content, and pause between steps as a person does, because the fault is in how the
// box, the page and the question interact and doesn't show when the steps are instant.
// They use XCTest because they run the app's event loop, which a Swift Testing run doesn't survive.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class LeavingWithCursorTests: XCTestCase {
    enum Page {
        case enter, ledger, settings
        var item: SidebarItem { switch self { case .enter: .enter; case .ledger: .ledger; case .settings: .settings } }
        var box: String { self == .settings ? "Standard savings" : "Balance for A" }
    }
    enum Way: CaseIterable { case otherPage, closeWindow, quit }

    func testEnterBalances() throws { for way in Way.allCases { try check(.enter, way) } }
    func testLedger() throws { for way in Way.allCases { try check(.ledger, way) } }
    func testSettings() throws { for way in Way.allCases { try check(.settings, way) } }

    func testEnterBalancesChangingMonth() throws {
        try inWindow { s, w in
            let field = try await w.typeInto(.enter)
            s.model.confirmLeaving([.enter]) { if $0 { s.enter.load(s.month) } }
            try await w.answer("Discard Changes")
            XCTAssertFalse(s.enter.hasUnsavedChanges)
            XCTAssertEqual(field.stringValue, "$10.00")
        }
    }

    /// Saving on the way out: the saved amount must not come back as a pending edit, which a later save would write
    /// over a newer balance. Repeated because the fault depended on timing.
    func testSavingTheLedgerOnTheWayOut() throws {
        for _ in 0..<4 {
            try inWindow { s, w in
                _ = try await w.typeInto(.ledger)
                s.model.section = .enter
                try await w.answer("Save")
                XCTAssertEqual(try s.row("A").balanceCents, 9900)
                XCTAssertEqual(s.model.pagesWithUnsavedEdits, [], "the saved amount came back")
                s.type("A", "$150.00")
                s.model.saveEnteredBalances()
                await w.pause()
                XCTAssertEqual(s.model.section, .ledger)
                XCTAssertEqual(s.model.pagesWithUnsavedEdits, [])
                XCTAssertEqual(try s.row("A").balanceCents, 15000)
            }
        }
    }

    /// Types an amount, leaves `way`, discards it; then the same again, cancelling.
    private func check(_ page: Page, _ way: Way) throws {
        try inWindow { s, w in
            var left: Bool?
            @MainActor func leave() {
                left = nil
                switch way {
                case .otherPage: s.model.section = .accounts
                case .closeWindow: w.window.performClose(nil)
                case .quit: s.model.confirmLeaving(s.model.pagesWithUnsavedEdits) { left = $0 } // as the app delegate does
                }
            }
            let field = try await w.typeInto(page)
            let typed = field.stringValue
            leave()
            try await w.answer("Cancel")
            XCTAssertTrue(s.model.hasUnsavedEdits(page.item), "\(page) \(way): Cancel lost the amount")
            XCTAssertEqual(field.stringValue, typed, "\(page) \(way)")
            XCTAssertEqual(s.model.section, page.item)
            XCTAssertTrue(w.window.isVisible)
            if way == .quit { XCTAssertEqual(left, false) }

            leave()
            try await w.answer("Discard Changes")
            XCTAssertEqual(s.model.pagesWithUnsavedEdits, [], "\(page) \(way): the discarded amount came back")
            XCTAssertNil(w.window.attachedSheet, "asked again")
            switch way {
            case .otherPage: XCTAssertEqual(s.model.section, .accounts)
            case .closeWindow: break // whether the window then closes is not this test's subject
            case .quit: XCTAssertEqual(left, true)
            }
        }
    }

    /// Runs `body` on a saved month while the app's event loop runs, so SwiftUI updates and sheets work as for a user.
    private func inWindow(_ body: @escaping @MainActor (Scratch, Window) async throws -> Void) throws {
        let s = try Scratch()
        s.record(s.month, ["A": 10, "B": 20, "C": 30])
        let w = Window(s.model)
        var result: Result<Void, Error>?
        Task {
            do { try await body(s, w); result = .success(()) } catch { result = .failure(error) }
            w.window.contentView = nil
            w.window.close()
            NSApp.stop(nil) // takes effect at the next event
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        NSApp.run()
        try XCTUnwrap(result).get()
    }

    struct Missing: Error { let what: String }

    /// Works as a real window, sheets included, but is never seen: transparent and far off screen.
    private final class InvisibleWindow: NSWindow {
        override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
        override func beginSheet(_ sheet: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {
            sheet.alphaValue = 0
            super.beginSheet(sheet, completionHandler: completionHandler)
        }
    }

    @MainActor final class Window {
        let model: AppModel
        let window: NSWindow

        init(_ model: AppModel) {
            _ = NSApplication.shared
            self.model = model
            NSApp.setActivationPolicy(.prohibited) // never takes the screen from whoever is using this Mac
            window = InvisibleWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 1000), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }

        func pause() async { try? await Task.sleep(for: .milliseconds(700)) }

        /// Shows `page`, types 99 over the amount in its box and leaves the cursor there.
        func typeInto(_ page: Page) async throws -> NSTextField {
            model.shownSection = page.item
            window.contentView = NSHostingView(rootView: ContentView().environment(model).background(WindowCloseGuard(model: model)))
            window.orderBack(nil)
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            // Without a window that is ordered in, the question would open on screen on its own.
            guard window.isVisible else { throw Missing(what: "the window") }
            await pause()
            guard let field = views(SelectingTextField.self, in: window.contentView)
                .first(where: { ($0.accessibilityLabel() ?? "").hasPrefix(page.box) }) else { throw Missing(what: page.box) }
            window.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
            (field.currentEditor() as? NSTextView)?.insertText("99", replacementRange: NSRange(location: NSNotFound, length: 0))
            await pause()
            XCTAssertNotNil(field.currentEditor(), "the cursor left the box")
            XCTAssertTrue(model.hasUnsavedEdits(page.item))
            return field
        }

        /// Clicks a button of the Save / Discard Changes / Cancel question.
        func answer(_ title: String) async throws {
            await pause()
            guard let b = views(NSButton.self, in: window.attachedSheet?.contentView).first(where: { $0.title == title })
            else { throw Missing(what: title) }
            b.performClick(nil)
            await pause()
        }

        private func views<V: NSView>(_ type: V.Type, in view: NSView?) -> [V] {
            guard let view else { return [] }
            return ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
        }
    }
}
