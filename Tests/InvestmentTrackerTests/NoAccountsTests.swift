// UX-13: with no accounts, the Dashboard and Enter balances say to add them first and open the account editor.
// XCTest, for the reason given in EnterBalancesSaveTests.
import AppKit
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class NoAccountsTests: XCTestCase {
    func testDashboardOffersAddAccount() throws { try checkNoAccounts(on: .dashboard) }
    func testEnterBalancesOffersAddAccount() throws { try checkNoAccounts(on: .enter) }

    private func checkNoAccounts(on section: SidebarItem) throws {
        let app = try TestApp()
        var result: Result<Void, Error>?
        Task {
            do {
                for id in app.ids { XCTAssertNil(app.model.deleteAccount(id)) }
                XCTAssertTrue(app.model.accounts.isEmpty)
                await app.show(section)

                let shown = self.texts(in: app.window.contentView)
                XCTAssertTrue(shown.contains("Add your accounts first"), "shown: \(shown)")
                for gone in ["Enter your first month", "Balances", "Accounts filled", "0 of 0", "Ready to save"] {
                    XCTAssertFalse(shown.contains(gone), "still shows \(gone)")
                }
                XCTAssertTrue(app.views(NSTableView.self, in: app.window.contentView).isEmpty, "the table still shows")

                // The fixture has a portal, and capturing from it is the other way to add accounts.
                if section == .enter { XCTAssertTrue(shown.contains("Capture from portals"), "shown: \(shown)") }

                try await app.press(["Add Account"])
                await app.settle(1)
                let sheet = self.texts(in: app.window.attachedSheet?.contentView)
                XCTAssertTrue(sheet.contains("Add an account"), "sheet: \(sheet)")
                result = .success(())
            } catch { result = .failure(error) }
            if let sheet = app.window.attachedSheet { app.window.endSheet(sheet) }
            app.close()
            NSApp.stop(nil) // takes effect at the next event
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        }
        NSApp.run()
        try XCTUnwrap(result).get()
    }

    /// Every label and value VoiceOver would find, the sidebar's included.
    private func texts(in element: Any?) -> [String] {
        guard let o = element as AnyObject? else { return [] }
        var found: [String] = []
        if let label = o.accessibilityLabel?() ?? nil { found.append(label) }
        if let value = (o as? NSObject).flatMap({ $0.responds(to: NSSelectorFromString("accessibilityValue")) ? $0.value(forKey: "accessibilityValue") as? String : nil }) {
            found.append(value)
        }
        for child in (o.accessibilityChildren?() ?? nil) ?? [] { found += texts(in: child) }
        return found
    }
}
