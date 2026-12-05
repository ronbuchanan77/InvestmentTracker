import Testing
@testable import InvestmentTrackerCore

@Test func ledgerMonthsSpanFirstRecordedToCurrent() {
    let lm = LedgerMonths(recorded: ["2025-03", "2024-11", "2026-10"], current: "2026-12")
    #expect(lm.years == [2026, 2025, 2024])
    #expect(lm.months(in: 2024) == [11, 12])
    #expect(lm.months(in: 2025) == Array(1...12))
    #expect(lm.months(in: 2026) == Array(1...12))
    #expect(lm.months(in: 2023) == [])
    #expect(lm.clamp("2023-05") == "2024-11")
    #expect(lm.clamp("2027-01") == "2026-12")
    #expect(lm.clamp("2025-06") == "2025-06")
}

@Test func ledgerMonthsStopAtCurrentMonth() {
    let lm = LedgerMonths(recorded: ["2026-01"], current: "2026-05")
    #expect(lm.years == [2026])
    #expect(lm.months(in: 2026) == [1, 2, 3, 4, 5])
}

@Test func ledgerMonthsWithNothingRecordedOfferOnlyCurrent() {
    let lm = LedgerMonths(recorded: [], current: "2026-12")
    #expect(lm.years == [2026])
    #expect(lm.months(in: 2026) == [12])
}

@Test func pickingAYearKeepsTheMonthWhenItCan() {
    let lm = LedgerMonths(recorded: ["2024-11"], current: "2026-05")
    #expect(lm.selecting(year: 2025, from: "2026-03") == "2025-03")
    #expect(lm.selecting(year: 2024, from: "2026-03") == "2024-11") // 2024 starts in November
    #expect(lm.selecting(year: 2026, from: "2025-09") == "2026-05") // 2026 stops at the current month
}
