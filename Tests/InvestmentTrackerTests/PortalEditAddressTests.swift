import Testing
@testable import InvestmentTracker

extension AppTests {
    @Test func editingThePortalAddressKeepsThePageAndWhatWasTyped() throws {
        let s = try Scratch()
        s.model.shownSection = .enter
        s.type("A", "$10.00")
        s.model.portal.onEditAddress?(s.bank)
        #expect(s.model.editingPortalAddress == .edit(s.bank))
        #expect(s.model.section == .enter)
        #expect(s.enter.hasUnsavedChanges)
    }
}
