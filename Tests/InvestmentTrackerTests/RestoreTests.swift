import Foundation
import Testing
@testable import InvestmentTracker
@testable import InvestmentTrackerCore

extension AppTests {
    @Test func aRestoreWarnsAboutUnsavedChangesAndCanBeUndoneFromItsSafetyCopy() throws {
        let s = try Scratch()
        s.record("2025-01", ["A": 100])
        let older = s.folder.appendingPathComponent("older.db")
        try Backup.backUp(try #require(s.model.ledger), to: older)
        s.record("2025-02", ["A": 200])

        let clean = try #require(s.model.restoreRequest(older))
        #expect(clean.title == "Replace your ledger with “older.db”?")
        #expect(clean.message.contains("Latest month: Jan 2025. 3 accounts."))
        #expect(!clean.message.contains("unsaved"))

        s.type("B", "50")
        #expect(try #require(s.model.restoreRequest(older)).message.hasSuffix("Your unsaved changes will be discarded."))

        let safety = try #require(s.model.restore(from: older))
        #expect(s.model.series.map(\.month) == ["2025-01"])
        #expect(s.model.pagesWithUnsavedEdits.isEmpty)

        let undo = try #require(s.model.restoreRequest(safety))
        #expect(undo.title == "Replace your ledger with “\(Backup.safetyCopyLabel(safety))”?")
        #expect(undo.message.contains("Latest month: Feb 2025."))
        _ = try #require(s.model.restore(from: undo.file))
        #expect(s.model.series.map(\.totalCents) == [100_00, 200_00])
    }
}
