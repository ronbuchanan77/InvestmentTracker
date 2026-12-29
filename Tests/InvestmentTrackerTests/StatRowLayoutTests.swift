// Summary cards fill the width of the window (issue #4): a short row stretches across, rather than hugging the left.
import XCTest
@testable import InvestmentTracker

final class StatRowLayoutTests: XCTestCase {
    private let spacing = Theme.sectionSpacing

    func testFourCardsSpreadAcrossAFullScreenWindow() {
        XCTAssertEqual(StatGridLayout.columns(count: 4, width: 1400, spacing: spacing), 4)
    }

    func testNeverMoreColumnsThanCards() {
        XCTAssertEqual(StatGridLayout.columns(count: 2, width: 1400, spacing: spacing), 2)
        XCTAssertEqual(StatGridLayout.columns(count: 0, width: 1400, spacing: spacing), 1)
    }

    func testNarrowWindowWrapsToFewerColumns() {
        XCTAssertEqual(StatGridLayout.columns(count: 4, width: 460, spacing: spacing), 2)
        XCTAssertEqual(StatGridLayout.columns(count: 4, width: 300, spacing: spacing), 1)
    }
}
