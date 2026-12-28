// The portal window when its page can't be loaded. The window is real but hidden. The address is on the reserved
// `.invalid` domain, which fails to load the way every address does with Wi-Fi off.
// XCTest, like the other window tests, because they wait on the app's own run loop.
import AppKit
import InvestmentTrackerCore
import WebKit
import XCTest
@testable import InvestmentTracker

@MainActor
final class PortalFailureTests: XCTestCase {
    private var window: NSWindow?

    func testAPageThatCannotLoadSaysSoAndOffersAWayOn() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited) // never takes the screen from whoever is using this Mac
        // SwiftUI builds the tree VoiceOver reads only when something asks for it.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let portal = Portal()
        portal.makeWindow = { [unowned self] rect, style in
            let w = QuietWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
            w.animationBehavior = .none
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            window = w
            return w
        }
        portal.windowFrame = NSRect(x: -20000, y: -20000, width: 1150, height: 820)
        defer { portal.stop() }
        var edited: Int64?
        portal.onEditAddress = { edited = $0 }
        let failures = { portal.log.filter { $0.contains("navigation:") }.count }

        portal.open(PortalProfile(id: "p", institutionId: 7, institutionName: "Maple", label: "Maple", owner: nil,
                                  accessId: "", url: URL(string: "https://portal.invalid/sign-in")!, reader: .generic))
        try await wait { failures() > 0 }

        XCTAssertEqual(portal.host, "portal.invalid")
        XCTAssertFalse(portal.isLoading)
        XCTAssertTrue(spoken().contains("Couldn't open this page. Check your connection or the portal address."), "\(spoken())")
        for wanted in ["Try Again", "Edit Address", "Back", "Reload"] {
            XCTAssertNotNil(button(wanted), "no \(wanted) button in the portal window: \(spoken())")
        }

        // The message is over the web view: a click on its buttons must not land on the page underneath.
        for wanted in ["Try Again", "Edit Address"] {
            let hit = try XCTUnwrap(viewUnder(wanted), "nothing to click at \(wanted)")
            XCTAssertNil(sequence(first: hit, next: \.superview).first { $0 is WKWebView }, "\(wanted) is under the page")
        }

        // Try Again asks for the same address, and says so again when it still can't be had.
        let before = failures()
        try press("Try Again")
        try await wait { failures() > before && portal.failure != nil }
        XCTAssertEqual(portal.failure?.url.absoluteString, "https://portal.invalid/sign-in")

        try press("Edit Address")
        try await wait { edited != nil }
        XCTAssertEqual(edited, 7)
        XCTAssertNil(portal.profile, "the portal window stayed open")
    }

    /// Waits for `done`, then a moment more for the window to catch up.
    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(done(), "timed out")
        try await Task.sleep(for: .milliseconds(500))
    }

    // SwiftUI's controls aren't AppKit views, so they're found in the accessibility tree, as VoiceOver finds them.
    private func elements() -> [NSObject] {
        func walk(_ o: Any) -> [NSObject] {
            guard let n = o as? NSObject else { return [] }
            let children = n.responds(to: NSSelectorFromString("accessibilityChildren")) ? n.value(forKey: "accessibilityChildren") as? [Any] : nil
            return [n] + (children ?? []).flatMap(walk)
        }
        return window?.contentView.map(walk) ?? []
    }

    private func text(_ n: NSObject, _ key: String) -> String? {
        n.responds(to: NSSelectorFromString(key)) ? n.value(forKey: key) as? String : nil
    }

    private func spoken() -> [String] {
        elements().flatMap { n in ["accessibilityLabel", "accessibilityValue"].compactMap { text(n, $0) } }.filter { !$0.isEmpty }
    }

    private func button(_ name: String) -> NSObject? {
        elements().first { text($0, "accessibilityRole") == NSAccessibility.Role.button.rawValue && text($0, "accessibilityLabel") == name }
    }

    /// The view a mouse click in the middle of a button would reach.
    private func viewUnder(_ name: String) -> NSView? {
        guard let window, let frame = button(name)?.value(forKey: "accessibilityFrame") as? NSRect else { return nil }
        let middle = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        return window.contentView?.hitTest(middle)
    }

    private func press(_ name: String) throws {
        _ = try XCTUnwrap(button(name), "no \(name) button").perform(NSSelectorFromString("accessibilityPerformPress"))
    }
}
