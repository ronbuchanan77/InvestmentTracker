import Testing
@testable import InvestmentTracker

/// UX-3: where Tab, Return and Shift-Tab go from a balance box.
struct BalanceFocusTests {
    @Test func forwardGoesToTheNextBox() {
        #expect(balanceFocus(from: 0, of: 9, backward: false) == .box(1))
        #expect(balanceFocus(from: 7, of: 9, backward: false) == .box(8))
    }

    @Test func forwardFromTheLastBoxGoesToSave() {
        #expect(balanceFocus(from: 8, of: 9, backward: false) == .save)
        #expect(balanceFocus(from: 0, of: 1, backward: false) == .save)
    }

    @Test func backwardGoesToThePreviousBox() {
        #expect(balanceFocus(from: 8, of: 9, backward: true) == .box(7))
        #expect(balanceFocus(from: 1, of: 9, backward: true) == .box(0))
    }

    @Test func backwardFromTheFirstBoxIsLeftToTheSystem() {
        #expect(balanceFocus(from: 0, of: 9, backward: true) == .system)
    }
}
