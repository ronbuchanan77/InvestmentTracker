// The names VoiceOver reads for the controls on each page, from the real views in a hidden window.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import XCTest
@testable import InvestmentTracker

@MainActor
final class VoiceOverLabelTests: XCTestCase {
    private let twins = ["RRSP, Sam, Northstar Investing", "RRSP, Kim, Northstar Investing"]

    func testEveryControlHasItsOwnName() async throws {
        let app = try TestApp()
        defer { app.close() }
        app.model.change { L in
            let north = try L.createInstitution(name: "Northstar Investing").id
            for name in ["Sam", "Kim"] {
                _ = try L.createAccount(NewAccount(institutionId: north, ownerId: try L.createOwner(name: name).id, name: "RRSP"))
            }
        }
        let month = Fmt.currentMonth()
        app.model.change { L in
            try L.saveMonth(month, manual: app.model.accounts.map { BalanceEntry(accountId: $0.id, cents: 100) })
        }

        await app.show(.enter)
        for a in app.model.accounts { app.model.enter.setValue(a.id, "$2.00") } // both rows get an "Edited" badge
        app.model.enter.failure = .init(text: "That page couldn't be read.")
        await app.settle()
        var names = spoken(app)
        expect(twins.map { "Balance for \($0)" } + twins.map { "Copy last month's balance for \($0)" } + twins.map { "Edited, \($0)" }
            + ["Dismiss message"], in: names)

        app.model.enter.discard()
        app.model.ledgerMonth = month
        await app.show(.ledger)
        names = spoken(app)
        expect(twins.map { "Balance for \($0)" } + twins.map { "History for \($0)" }, in: names)

        UserDefaults.standard.set(AccountsTab.accounts.rawValue, forKey: "accountsTab")
        await app.show(.accounts)
        names = spoken(app)
        expect(["Find account"] + ["Edit ", "Alias for ", "Owner of ", "Tax bucket for "].flatMap { p in twins.map { p + $0 } }
            + twins.map { "\($0) active" }
            + twins.map { "Reorder \($0)" }, in: names)

        await app.show(.settings)
        expect(["Growth rate, percent a year", "Standard savings, dollars a year"], in: spoken(app))

        app.window.contentView = NSHostingView(rootView: SetupAssistant().environment(app.model))
        await app.settle()
        for _ in 0..<3 { try await app.press(["Get Started", "Continue"]) }
        await app.settle()
        expect(twins.map { "Edit \($0)" }, in: spoken(app))
    }

    private func expect(_ wanted: [String], in names: [String], file: StaticString = #filePath, line: UInt = #line) {
        for name in wanted {
            XCTAssertEqual(names.filter { $0 == name }.count, 1, "“\(name)” in \(names)", file: file, line: line)
        }
    }

    /// The name of every control, from the tree VoiceOver reads, and from the text boxes, which are AppKit views.
    /// The tree can list one control more than once, so a name counts once for each place on screen it is found.
    private func spoken(_ app: TestApp) -> [String] {
        var seen: [ObjectIdentifier: NSObject] = [:], found: [(name: String, frame: NSRect)] = [] // holds each element, so none is reused
        let controls: [NSAccessibility.Role] = [.button, .textField, .checkBox, .popUpButton, .menuButton, .image]
        func text(_ o: NSObject, _ key: String) -> String? {
            o.responds(to: NSSelectorFromString(key)) ? o.value(forKey: key) as? String : nil
        }
        func add(_ name: String, _ o: NSObject) {
            let frame = (o.value(forKey: "accessibilityFrame") as? NSRect) ?? .zero
            if !found.contains(where: { $0.name == name && $0.frame.intersects(frame) }) { found.append((name, frame)) }
        }
        func walk(_ any: Any) {
            guard let o = any as? NSObject, seen.updateValue(o, forKey: ObjectIdentifier(o)) == nil else { return }
            if let role = text(o, "accessibilityRole"), controls.contains(.init(rawValue: role)),
               let name = text(o, "accessibilityLabel"), !name.isEmpty { add(name, o) }
            if o.responds(to: NSSelectorFromString("accessibilityChildren")) {
                (o.value(forKey: "accessibilityChildren") as? [Any])?.forEach(walk)
            }
        }
        // A table's cells aren't in the window's tree until asked for view by view.
        func walk(view: NSView) {
            if let field = view as? NSTextField {
                if seen.updateValue(field, forKey: ObjectIdentifier(field)) == nil, field.isEditable,
                   let name = field.accessibilityLabel(), !name.isEmpty { add(name, field) }
            } else {
                walk(view as Any)
            }
            view.subviews.forEach { walk(view: $0) }
        }
        if let content = app.window.contentView {
            walk(content as Any)
            walk(view: content)
        }
        return found.map(\.name)
    }
}
