import Foundation
import Testing
@testable import InvestmentTrackerCore

@Test func moneyFormatsLikeTheWebApp() {
    #expect(Fmt.money(138585906) == "$1,385,859.06")
    #expect(Fmt.money(5) == "$0.05")
    #expect(Fmt.money(nil) == "—")
    #expect(Fmt.money(138585956, decimals: false) == "$1,385,860")
    #expect(Fmt.signedMoney(406676) == "+$4,066.76")
    #expect(Fmt.signedMoney(-406676) == "−$4,066.76")
    #expect(Fmt.signedMoney(0) == "$0.00")
    #expect(Fmt.signedPct(0.0029386) == "+0.29%")
    #expect(Fmt.signedPct(-0.25) == "−25.00%")
    #expect(Fmt.axisMoney(125_000_000) == "$1,250,000")
    #expect(Fmt.compactMoney(125_000_000) == "+$1.25M")
    #expect(Fmt.compactMoney(-4_200_000) == "−$42k")
    #expect(Fmt.monthLabel("2026-12") == "Dec 2026")
    #expect(Fmt.shortMonth("2026-01") == "Jan ’26")
}

@Test func parseCentsAcceptsWhatTheWebAppAccepts() {
    #expect(Fmt.parseCents("1,234.56") == 123456)
    #expect(Fmt.parseCents("$1234.5") == 123450)
    #expect(Fmt.parseCents(" 7 ") == 700)
    #expect(Fmt.parseCents("1.234") == nil)
    #expect(Fmt.parseCents("-5") == nil)
    #expect(Fmt.parseCents("abc") == nil)
    #expect(Fmt.parseCents(".5") == nil)
}

private func point(_ month: String, _ total: Int64, incomplete: Bool = false) -> SeriesPoint {
    SeriesPoint(month: month, totalCents: total, momCents: nil, momPct: nil, byOwner: [:], byBucket: [:], byInstitution: [:],
                accounts: [], missing: incomplete ? ["X"] : [], incomplete: incomplete)
}

@Test func monthlyStepsSkipTheVeryFirstMonth() {
    let s = [point("2026-09", 100), point("2026-10", 150), point("2026-11", 120, incomplete: true)]
    let r = buildSteps(s, months: 12)
    #expect(!r.yearly)
    #expect(r.steps.map(\.label) == ["Oct ’26", "Nov ’26"])
    #expect(r.steps[1].changeCents == -30)
    #expect(r.steps[1].incomplete)
    // A 6-month window that starts mid-history compares its first month with the month before it.
    #expect(buildSteps(s, months: 2).steps.map(\.from) == ["2026-09", "2026-10"])
}

@Test func yearlyStepsRunFromLastSnapshotOfPreviousYear() {
    let s = [point("2024-06", 100), point("2024-12", 200), point("2025-12", 260), point("2026-03", 300)]
    let r = buildSteps(s, months: 0)
    #expect(r.yearly)
    #expect(r.steps.map(\.label) == ["2024", "2025", "2026 YTD"])
    #expect(r.steps[0].startCents == 0 && r.steps[0].pct == nil) // history starts from $0
    #expect(r.steps[1].from == "2024-12" && r.steps[1].changeCents == 60)
    #expect(r.steps[2].from == "2025-12" && r.steps[2].changeCents == 40)
    #expect(buildSteps(s, months: 36).steps.count == 3)
}

@Test func niceAxisRoundsToFriendlySteps() {
    let r = niceAxis(1_130_000, 1_400_000)
    #expect(r.domain == 1_100_000...1_400_000)
    #expect(r.ticks == [1_100_000, 1_200_000, 1_300_000, 1_400_000]) // 54,000 raw step rounds up to 100,000, as in the web app
}

@Test func dimensionKeysOrderOwnersFirst() {
    let p = SeriesPoint(month: "2026-01", totalCents: 3, momCents: nil, momPct: nil,
                        byOwner: ["Joint": 1, "Pat": 1, "Lee": 1], byBucket: ["TFSA": 1, "Registered": 2], byInstitution: [:],
                        accounts: [], missing: [], incomplete: false)
    #expect(ChartDimension.owner.keys(in: [p], ownerOrder: ["Pat", "Lee", "Joint"]) == ["Pat", "Lee", "Joint"])
    // Owners the order doesn't know (or no order at all) follow alphabetically.
    #expect(ChartDimension.owner.keys(in: [p], ownerOrder: ["Lee"]) == ["Lee", "Joint", "Pat"])
    #expect(ChartDimension.owner.keys(in: [p]) == ["Joint", "Lee", "Pat"])
    #expect(ChartDimension.bucket.keys(in: [p]) == ["Registered", "TFSA"])
    #expect(ChartDimension.total.keys(in: [p]) == ["Net worth"])
}

@Test func tidyAndMonthArithmetic() {
    #expect(Fmt.tidyMoneyInput("1234.5") == "$1,234.50")
    #expect(Fmt.tidyMoneyInput("12a") == "12a")
    #expect(Fmt.addMonths("2026-12", 1) == "2027-01")
    #expect(Fmt.addMonths("2026-01", -1) == "2025-12")
    #expect(Fmt.addMonths("2026-05", -17) == "2024-12")
}

@Test func moneyInputFormatsWhileTyping() {
    #expect(Fmt.liveMoneyInput("") == "")
    #expect(Fmt.liveMoneyInput("5") == "$5")
    #expect(Fmt.liveMoneyInput("1234567") == "$1,234,567")
    #expect(Fmt.liveMoneyInput("$1,234,5678") == "$12,345,678")
    #expect(Fmt.liveMoneyInput("1234.") == "$1,234.")
    #expect(Fmt.liveMoneyInput("1234.5") == "$1,234.5")
    #expect(Fmt.liveMoneyInput("1234.567") == "$1,234.56")   // at most two decimals
    #expect(Fmt.liveMoneyInput("1.2.3") == "$1.23")          // only the first point counts
    #expect(Fmt.liveMoneyInput(".5") == "$0.5")
    #expect(Fmt.liveMoneyInput("$05") == "$5")               // typed after a lone 0
    #expect(Fmt.liveMoneyInput("$0") == "$0")
    #expect(Fmt.liveMoneyInput("12a3") == "$123")            // letters are dropped
    #expect(Fmt.liveMoneyInput("abc") == "")
    #expect(Fmt.liveMoneyInput("$") == "")
}

@Test func moneyInputTidiesWhenLeft() {
    #expect(Fmt.tidyMoneyInput("$1,234.5") == "$1,234.50")
    #expect(Fmt.tidyMoneyInput("$1,234.") == "$1,234.00")
    #expect(Fmt.tidyMoneyInput("$1,234.56", decimals: false) == "$1,235")
    #expect(Fmt.tidyMoneyInput("") == "")
    #expect(Fmt.tidyMoneyInput("-5") == "-5") // invalid stays as typed
}

@Test func typedMoneyThatWouldChangeTheAmountIsLeftAsTyped() {
    for text in ["1.234,56", "1.2.3", "1234.567", "12a3", "abc", "(500)", "5-", "--5"] {
        #expect(Fmt.typedMoneyInput(text) == text)
        #expect(Fmt.moneyInputError(text) == "Not a number")
    }
    for text in ["-500", "-$1,234.56", "$-5", "−500", "-"] {
        #expect(Fmt.typedMoneyInput(text) == text)
        #expect(Fmt.moneyInputError(text) == "Balances can't be negative. Type 0 for an empty account.")
    }
}

@Test func typedMoneyAcceptsDollarSignsCommasAndSpaces() {
    #expect(Fmt.typedMoneyInput(" $ 1,234.56 ") == "$1,234.56")
    #expect(Fmt.typedMoneyInput("1 234\u{00A0}567") == "$1,234,567")
    #expect(Fmt.typedMoneyInput("500\n") == "$500")
    for text in ["", "$", ".", ".5", "1234."] { #expect(Fmt.moneyInputError(text) == nil) }
}

@Test func chartsNeedASecondMonth() {
    #expect(!hasChartHistory([]))
    #expect(!hasChartHistory([point("2026-11", 100)]))
    #expect(hasChartHistory([point("2026-11", 100), point("2026-12", 100)]))
}
