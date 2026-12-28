// The Tax bucket box offers suggestions, which macOS shows as a list of its own. Narrowing that list while nobody
// was typing crashed the app (NSTableViewException) as soon as the Accounts table was scrolled. These show the real
// views in a window nobody sees; AppKit's exception fails the test.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class BucketSuggestionTests: XCTestCase {
    /// More accounts than fit in the window, so scrolling builds new rows.
    func testScrollingTheAccountsTable() throws {
        let s = try manyAccounts()
        UserDefaults.standard.removeObject(forKey: "accountsTab")
        let window = show(ContentView().environment(s.model), height: 640) { s.model.section = .accounts }
        defer { window.close() }
        let table = try XCTUnwrap(all(NSTableView.self, in: window.contentView).first { $0.numberOfRows > 20 })
        for row in [table.numberOfRows - 1, 0, table.numberOfRows - 1] {
            table.scrollRowToVisible(row)
            pump(0.4)
        }
    }

    func testTypingInATaxBucketBox() throws {
        let s = try manyAccounts()
        UserDefaults.standard.removeObject(forKey: "accountsTab")
        let window = show(ContentView().environment(s.model), height: 900) { s.model.section = .accounts }
        defer { window.close() }
        let box = try XCTUnwrap(all(NSTextField.self, in: window.contentView).first { $0.stringValue == "TFSA" })
        try type(["", "T", "TF", "TFSAx", "", "Reg"], into: box, in: window)
        window.makeFirstResponder(nil)
        pump(0.4)
    }

    func testOpeningAndTypingInTheEditSheet() throws {
        let s = try manyAccounts()
        let window = show(AccountEditorSheet(target: .edit(s.id("A"))).environment(s.model), height: 640) {}
        defer { window.close() }
        let box = try XCTUnwrap(all(NSTextField.self, in: window.contentView).first { $0.stringValue == "TFSA" })
        try type(["", "T", "TFSAx", ""], into: box, in: window)
    }

    // ----- helpers -----

    private func manyAccounts() throws -> Scratch {
        let s = try Scratch()
        let ledger = try XCTUnwrap(s.model.ledger)
        try ledger.updateAccount(s.id("A"), AccountPatch(taxBucket: "TFSA"))
        for i in 0..<20 {
            _ = try ledger.createAccount(NewAccount(institutionId: s.bank, ownerId: s.owner, name: "X\(i)", taxBucket: "TFSA"))
        }
        try s.model.reload()
        return s
    }

    private func show(_ view: some View, height: CGFloat, then: () -> Void) -> NSWindow {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let window = QuietWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: height),
                                 styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: view)
        window.setContentSize(NSSize(width: 1320, height: height))
        window.orderBack(nil)
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        pump(0.6)
        then()
        pump(0.8)
        return window
    }

    private func type(_ texts: [String], into box: NSTextField, in window: NSWindow) throws {
        XCTAssertTrue(window.makeFirstResponder(box))
        pump(0.3)
        let editor = try XCTUnwrap(box.currentEditor() as? NSTextView)
        for text in texts {
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            pump(0.3)
        }
    }

    private func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func all<V: NSView>(_ type: V.Type, in view: NSView?) -> [V] {
        guard let view else { return [] }
        return ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }
}
