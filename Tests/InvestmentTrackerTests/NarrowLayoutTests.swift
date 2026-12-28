// The Enter balances and Accounts tables fit the window at its smallest size. These show the app's real window
// content, hidden, with a 30-character institution name.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class NarrowLayoutTests: XCTestCase {
    private let longName = "Northern Lakes Savings & Trust" // 30 characters

    func testRoomyTablesShowEveryColumn() {
        XCTAssertEqual(TableLayout.enter(width: 900), TableLayout(foldsOwnerAndInstitution: false, showsLastMonth: true))
        XCTAssertEqual(TableLayout.accounts(width: 1000), TableLayout(foldsOwnerAndInstitution: false, showsLastMonth: true))
    }

    /// 655 pt is what the tables get in the smallest window; 875 pt in a 1200 pt one.
    func testOwnerAndInstitutionFoldUnderTheAccountBeforeAnythingIsHidden() {
        XCTAssertEqual(TableLayout.enter(width: 655), TableLayout(foldsOwnerAndInstitution: true, showsLastMonth: true))
        XCTAssertEqual(TableLayout.accounts(width: 655), TableLayout(foldsOwnerAndInstitution: true, showsLastMonth: true))
        XCTAssertTrue(TableLayout.accounts(width: 875).foldsOwnerAndInstitution)
    }

    func testLastMonthIsHiddenLast() {
        XCTAssertEqual(TableLayout.enter(width: 540), TableLayout(foldsOwnerAndInstitution: true, showsLastMonth: false))
    }

    func testInstitutionPillFitsTheWidthItIsGiven() {
        let pill = NSHostingController(rootView: InstitutionPill(longName))
        XCTAssertLessThanOrEqual(pill.sizeThatFits(in: CGSize(width: 90, height: 100)).width, 90)
    }

    func testEnterBalancesTableFitsTheSmallestWindow() throws {
        try inSmallestWindow(.enter)
    }

    func testAccountsTableFitsTheSmallestWindow() throws {
        try inSmallestWindow(.accounts)
    }

    /// Fails if any column reaches past what can be seen without scrolling sideways.
    private func inSmallestWindow(_ section: SidebarItem) throws {
        let s = try Scratch()
        s.model.change { try $0.updateInstitution(s.bank, name: self.longName) }
        s.enter.loadIfNeeded()
        UserDefaults.standard.removeObject(forKey: "accountsTab")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let window = QuietWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        Task {
            s.model.section = section
            window.contentView = NSHostingView(rootView: ContentView().environment(s.model))
            window.setContentSize(NSSize(width: 980, height: 640))
            window.orderBack(nil)
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            try? await Task.sleep(for: .milliseconds(1200))
            self.checkTable(in: window)
            window.contentView = nil
            window.close()
            NSApp.stop(nil) // takes effect at the next event
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        NSApp.run()
    }

    private func checkTable(in window: NSWindow) {
        XCTAssertEqual(window.contentView?.frame.width, 980)
        guard let table = tables(in: window.contentView).first, let scroll = table.enclosingScrollView else {
            return XCTFail("no table")
        }
        let visible = scroll.contentView.bounds.width
        XCTAssertGreaterThan(table.numberOfRows, 0)
        for i in 0..<table.numberOfColumns {
            XCTAssertLessThanOrEqual(table.rect(ofColumn: i).maxX, visible + 0.5,
                                     "column \(i) \"\(table.tableColumns[i].title)\" is cut off (\(visible) pt visible)")
        }
    }

    private func tables(in view: NSView?) -> [NSTableView] {
        guard let view else { return [] }
        return ((view as? NSTableView).map { [$0] } ?? []) + view.subviews.flatMap { tables(in: $0) }
    }
}
