// Demo mode (issue #18): a made-up household's ledger, about twenty years long, that shows off what the app does.
// Started with `-demo` (see LedgerLocation.isDemo). Every name, institution, account number and amount here is
// invented. The yearly savings follow typical Canadian household savings, paid in the way Canadians usually do (RRSPs
// before the February deadline, TFSAs when new room opens in January, a workplace pension every month). Growth comes
// from DemoMarket: each account holds its own mix of Canadian stocks, US stocks, bonds or savings, so balances follow
// what markets actually did over the period.
import Foundation

public enum DemoLedger {
    /// Replaces whatever is at `path` with a fresh demo ledger ending at the month before `now`'s, and opens it.
    /// The demo is rebuilt on every demo launch, so edits made while trying the app don't pile up.
    public static func create(at path: String, now: Date = Date()) throws -> LedgerService {
        let fm = FileManager.default
        for ext in ["", "-wal", "-shm"] where fm.fileExists(atPath: path + ext) {
            try fm.removeItem(atPath: path + ext)
        }
        let ledger = try LedgerService(path: path)
        try populate(ledger, now: now)
        return ledger
    }

    /// Fills an empty ledger with the demo household: 240 monthly snapshots ending the month before `now`.
    /// The current month is left empty, ready to try Enter balances on.
    public static func populate(_ L: LedgerService, now: Date = Date()) throws {
        let last = Fmt.addMonths(Fmt.currentMonth(now), -1)
        let first = Fmt.addMonths(last, -(MONTHS - 1))
        var rng = SplitMix64(seed: 18)
        try L.db.tx {
            try insertPeople(L)
            let accts = demoAccounts()
            for (n, a) in accts.enumerated() {
                try L.db.run("""
                    INSERT INTO accounts (id, institution_id, owner_id, name, alias, last4, match_text, tax_bucket, sort_order, active, created_at)
                    VALUES (?,?,?,?,?,?,?,?,?,?,?)
                    """, a.id, a.institution, a.owner, a.name, a.alias, last4(of: a.match), a.match, a.bucket, (n + 1) * 10,
                    a.closes == nil, stamp(max(a.opens, first), day: 1, hour: 19))
            }

            var balance: [String: Double] = [:]
            var totals: [String: Int64] = [:]
            var deposits: [String: [String: Double]] = [:] // year → account → this year's deposits by month
            var month = first
            while month <= last {
                let year = Int(month.prefix(4))!
                if month == first || month.hasSuffix("-01") {
                    deposits[String(year)] = depositPlan(year: year, accounts: accts, from: first, to: last)
                }
                let market = DemoMarket.returns(month, &rng)
                // A matured or closed account's money moves to the emergency fund the month after it closes.
                for a in accts {
                    if let c = a.closes, Fmt.addMonths(c, 1) == month, let moved = balance.removeValue(forKey: a.id) {
                        balance[HISA, default: 0] += moved
                    }
                }
                for a in accts where a.isOpen(month, from: first) {
                    let deposit = deposits[String(year)]?[a.id + "@" + month] ?? 0
                    if let prev = balance[a.id] {
                        balance[a.id] = max(0, prev * (1 + a.growth(market, year: year, &rng)) + deposit)
                    } else {
                        balance[a.id] = a.startCents + deposit // opening month: no growth yet
                    }
                }

                let snapDate = try monthEnd(month)
                try L.db.run("INSERT INTO snapshots (snapshot_date, created_at) VALUES (?,?)", snapDate, stamp(Fmt.addMonths(month, 1), day: 2, hour: 20))
                let snapId = try L.db.get("SELECT last_insert_rowid() AS id")!.int("id")!
                var total: Int64 = 0
                for a in accts where a.isOpen(month, from: first) && !(month == GAP.month && a.id == GAP.account) {
                    let cents = Int64(balance[a.id]!.rounded())
                    total += cents
                    try record(L, snapId: snapId, month: month, account: a, cents: cents)
                }
                totals[month] = total
                month = Fmt.addMonths(month, 1)
            }

            try insertGoalsAndPlan(L, totals: totals, last: last)
            try L.setSetting(SETUP_DONE_KEY, isoNow(now))
            try L.setSetting("last_backup_at", isoNow(now.addingTimeInterval(-9 * 86400)))
            try L.setSetting("db_created_at", isoNow(now.addingTimeInterval(-Double(MONTHS) * 30.4 * 86400)))
        }
    }

    /// Splits a year's savings across the accounts open that year, by their weights and how many months each is
    /// open, and places each share on the account's schedule. Keys are "accountId@YYYY-MM". The deposits add up to
    /// the year's savings (prorated when the demo starts or ends partway through the year).
    static func depositPlan(year: Int, accounts: [DemoAccount], from first: String, to last: String) -> [String: Double] {
        let months = (1...12).map { String(format: "%04d-%02d", year, $0) }.filter { $0 >= first && $0 <= last }
        guard !months.isEmpty else { return [:] }
        let openMonths = Dictionary(uniqueKeysWithValues: accounts.map { a in (a.id, months.filter { a.isOpen($0, from: first) }) })
        let parts = accounts.map { ($0, $0.weight(year) * Double(openMonths[$0.id]!.count)) }.filter { $0.1 > 0 }
        let sum = parts.reduce(0) { $0 + $1.1 }
        guard sum > 0 else { return [:] }
        let yearTotal = yearlySavings(year) * Double(months.count) / 12
        var out: [String: Double] = [:]
        for (a, part) in parts {
            let share = yearTotal * part / sum
            let open = openMonths[a.id]!
            switch a.schedule {
            case .monthly:
                for m in open { out[a.id + "@" + m, default: 0] += share / Double(open.count) }
            case .lump(let mm):
                let target = String(format: "%04d-%02d", year, mm)
                out[a.id + "@" + (open.contains(target) ? target : open.first!), default: 0] += share
            }
        }
        return out
    }

    // ---------- the household ----------

    static let MONTHS = 240
    static let ALEX: Int64 = 1, SAM: Int64 = 2, JOINT: Int64 = 3
    static let MAPLEWOOD: Int64 = 1, NORTHSTAR: Int64 = 2, HARBOUR: Int64 = 3, LAKESHORE: Int64 = 4
    static let HISA = "DEMO-JOINT-HISA"
    /// One balance left out, so the Ledger shows how an incomplete month looks.
    static let GAP = (month: "2016-08", account: "DEMO-SAM-TFSA")

    private static func insertPeople(_ L: LedgerService) throws {
        for (id, name, full) in [(ALEX, "Alex", "ALEX MORGAN"), (SAM, "Sam", "SAMANTHA MORGAN"), (JOINT, "Joint", nil)] {
            try L.db.run("INSERT INTO owners (id, name, full_name, sort_order) VALUES (?,?,?,?)", id, name, full, Int(id) * 10)
        }
        for (id, name, url) in [(MAPLEWOOD, "Maplewood Bank", "https://online.maplewoodbank.example/sign-in"),
                                (NORTHSTAR, "Northstar Investing", "https://my.northstarinvesting.example/login"),
                                (HARBOUR, "Harbour Pension Services", nil),
                                (LAKESHORE, "Lakeshore Credit Union", nil)] as [(Int64, String, String?)] {
            try L.db.run("INSERT INTO institutions (id, name, portal_url, sort_order) VALUES (?,?,?,?)", id, name, url, Int(id) * 10)
        }
        // Maplewood: one sign-in each. Northstar: one household login that sees everyone's accounts.
        try L.db.run("INSERT INTO sign_ins (institution_id, login_id, owner_id, sort_order) VALUES (?,?,?,10), (?,?,?,20), (?,?,NULL,30)",
                     MAPLEWOOD, "alex.demo", ALEX, MAPLEWOOD, "sam.demo", SAM, NORTHSTAR, "morgan-household")
    }

    /// What an account holds: a mix of stocks (part Canadian, the rest US) and bonds, or savings at a bank rate,
    /// or a fixed-rate GIC.
    enum Holding {
        case mix(stocks: (Int) -> Double, canadian: Double)
        case savings
        case gic(rate: Double)
    }

    /// When an account's share of the year's savings goes in: spread over the months, or all in one month.
    enum Schedule { case monthly, lump(month: Int) }

    struct DemoAccount {
        let id: String, institution: Int64, owner: Int64, name: String, alias: String?, match: String?, bucket: String
        let opens: String, closes: String?, startCents: Double, holding: Holding, schedule: Schedule
        /// Share of a year's savings this account gets, relative to the other accounts open that year.
        let weight: (Int) -> Double

        func isOpen(_ month: String, from first: String) -> Bool {
            month >= max(opens, first) && (closes.map { month <= $0 } ?? true)
        }

        /// This month's growth. Funds track their mix closely, with a little of their own drift.
        func growth(_ m: DemoMarket.Month, year: Int, _ rng: inout SplitMix64) -> Double {
            switch holding {
            case .savings: return m.cash
            case .gic(let rate): return pow(1 + rate, 1.0 / 12) - 1
            case .mix(let stocks, let canadian):
                let s = stocks(year)
                let equity = canadian * m.canada + (1 - canadian) * m.us
                return s * equity + (1 - s) * m.bonds - DemoMarket.fee / 12 + rng.normal() * 0.002
            }
        }
    }

    static func demoAccounts() -> [DemoAccount] {
        [
            DemoAccount(id: "DEMO-ALEX-RRSP", institution: NORTHSTAR, owner: ALEX, name: "RRSP", alias: nil,
                        match: "4401-118823", bucket: "Registered", opens: "2006-01", closes: nil, startCents: 9_500_00,
                        holding: .mix(stocks: { _ in 0.8 }, canadian: 0.4), schedule: .lump(month: 2), weight: { _ in 3 }),
            DemoAccount(id: "DEMO-SAM-RRSP", institution: NORTHSTAR, owner: SAM, name: "RRSP", alias: nil,
                        match: "4401-207754", bucket: "Registered", opens: "2006-01", closes: nil, startCents: 6_200_00,
                        holding: .mix(stocks: { _ in 0.6 }, canadian: 0.4), schedule: .lump(month: 2),
                        weight: { $0 < 2016 ? 2.5 : 1 }),
            // Alex pays into a spousal RRSP once Sam's own room is mostly used by Sam's workplace plan.
            DemoAccount(id: "DEMO-SAM-SPOUSAL", institution: NORTHSTAR, owner: SAM, name: "Spousal RRSP", alias: nil,
                        match: "4401-309961", bucket: "Spousal RRSP", opens: "2016-02", closes: nil, startCents: 0,
                        holding: .mix(stocks: { _ in 0.6 }, canadian: 0.4), schedule: .lump(month: 2), weight: { _ in 1.5 }),
            // Year-end bonus money, mostly Canadian dividend payers.
            DemoAccount(id: "DEMO-JOINT-NONREG", institution: NORTHSTAR, owner: JOINT, name: "Joint Investment", alias: nil,
                        match: "4401-415530", bucket: "Non-Registered", opens: "2013-06", closes: nil, startCents: 2_000_00,
                        holding: .mix(stocks: { _ in 1.0 }, canadian: 0.7), schedule: .lump(month: 12), weight: { _ in 1.2 }),
            // TFSAs started in January 2009; new room each January.
            DemoAccount(id: "DEMO-ALEX-TFSA", institution: MAPLEWOOD, owner: ALEX, name: "TFSA", alias: nil,
                        match: "88-31-56021", bucket: "TFSA", opens: "2009-01", closes: nil, startCents: 0,
                        holding: .mix(stocks: { _ in 0.7 }, canadian: 0.35), schedule: .lump(month: 1), weight: { _ in 2 }),
            DemoAccount(id: "DEMO-SAM-TFSA", institution: MAPLEWOOD, owner: SAM, name: "TFSA", alias: nil,
                        match: "88-31-56094", bucket: "TFSA", opens: "2009-01", closes: nil, startCents: 0,
                        holding: .mix(stocks: { _ in 0.7 }, canadian: 0.35), schedule: .lump(month: 1), weight: { _ in 2 }),
            DemoAccount(id: HISA, institution: MAPLEWOOD, owner: JOINT, name: "High Interest Savings",
                        alias: "Emergency fund", match: "77-00-12840", bucket: "Non-Registered", opens: "2006-01", closes: nil,
                        startCents: 3_500_00, holding: .savings, schedule: .monthly, weight: { $0 < 2012 ? 1.2 : 0.25 }),
            // Monthly contributions for the kids' education, moving to bonds as they near university.
            DemoAccount(id: "DEMO-JOINT-RESP", institution: MAPLEWOOD, owner: JOINT, name: "Family RESP", alias: nil,
                        match: "RESP", bucket: "RESP", opens: "2015-03", closes: nil, startCents: 0,
                        holding: .mix(stocks: { $0 < 2021 ? 0.8 : max(0.35, 0.8 - 0.09 * Double($0 - 2020)) }, canadian: 0.5),
                        schedule: .monthly, weight: { _ in 0.9 }),
            // Payroll deductions every month into a target-date fund.
            DemoAccount(id: "DEMO-ALEX-DCPP", institution: HARBOUR, owner: ALEX, name: "Defined Contribution Pension",
                        alias: "Alex's work pension", match: nil, bucket: "Registered", opens: "2011-04", closes: nil,
                        startCents: 0, holding: .mix(stocks: { _ in 0.75 }, canadian: 0.35), schedule: .monthly,
                        weight: { _ in 2 }),
            // Bought before the demo starts; matured after five years into the emergency fund.
            DemoAccount(id: "DEMO-JOINT-GIC", institution: LAKESHORE, owner: JOINT, name: "5-Year GIC", alias: nil,
                        match: nil, bucket: "Non-Registered", opens: "2006-01", closes: "2011-11", startCents: 5_000_00,
                        holding: .gic(rate: 0.041), schedule: .monthly, weight: { _ in 0 }),
        ]
    }

    // ---------- money ----------

    /// What the household saves in a year, in cents: in line with typical Canadian household savings (a few
    /// percent of after-tax income), rising slowly with income, with the 2020–21 jump when spending stopped.
    static func yearlySavings(_ year: Int) -> Double {
        let table: [Int: Double] = [
            2006: 5_400, 2007: 5_800, 2008: 6_000, 2009: 6_600, 2010: 6_500, 2011: 6_800, 2012: 7_000,
            2013: 7_200, 2014: 7_400, 2015: 7_800, 2016: 7_900, 2017: 8_200, 2018: 8_400, 2019: 8_800,
            2020: 15_500, 2021: 13_800, 2022: 9_600, 2023: 10_200, 2024: 10_900, 2025: 11_400, 2026: 11_800,
        ]
        if let d = table[year] { return d * 100 }
        let edge = year < 2006 ? 2006 : 2026
        return table[edge]! * 100 * pow(1.03, Double(year - edge))
    }

    // ---------- writing a balance ----------

    /// Writes one balance with an audit trail that looks like it was entered at the start of the next month:
    /// typed for institutions without a portal and before portals were used (2019), captured after. A few
    /// balances show the other paths: a capture edited before saving, a typo fixed later, and an overwrite.
    private static func record(_ L: LedgerService, snapId: Int64, month: String, account a: DemoAccount, cents: Int64) throws {
        let date = try monthEnd(month)
        let next = Fmt.addMonths(month, 1)
        let at = stamp(next, day: 2 + Int(a.institution), hour: 20)
        let portal = (a.institution == MAPLEWOOD || a.institution == NORTHSTAR) && month >= "2019-01"
        var source = portal ? "scrape" : "manual"
        var original: Int64? = nil
        var audit: [(action: String, old: Int64?, new: Int64?, source: String, at: String)] = []

        switch (month, a.id) {
        case ("2021-03", "DEMO-ALEX-RRSP"):
            // The page counted a trade that hadn't settled; the user corrected it before saving.
            original = cents + 41_237
            source = "adjustment"
            audit.append(("create", original, cents, "adjustment", at))
        case ("2018-06", "DEMO-ALEX-DCPP"):
            // Typed with two digits swapped, fixed from the Ledger a week later.
            let typo = swapDigits(cents)
            original = typo
            source = "adjustment"
            audit.append(("create", nil, typo, "manual", at))
            audit.append(("adjust", typo, cents, "adjustment", stamp(next, day: 11, hour: 9)))
        case ("2023-09", "DEMO-SAM-RRSP"):
            // Captured, then overwritten by a typed value from the year-end statement.
            let first = cents - 18_450
            source = "manual"
            audit.append(("create", nil, first, "scrape", at))
            audit.append(("overwrite", first, cents, "manual", stamp(next, day: 20, hour: 18)))
        default:
            audit.append(("create", nil, cents, source, at))
        }
        try L.db.run("""
            INSERT INTO balances (snapshot_id, account_id, balance_cents, source, original_cents, created_at, updated_at)
            VALUES (?,?,?,?,?,?,?)
            """, snapId, a.id, cents, source, original, audit[0].at, audit.last!.at)
        for e in audit {
            try L.db.run("INSERT INTO audit_log (snapshot_date, account_id, action, old_cents, new_cents, source, at) VALUES (?,?,?,?,?,?,?)",
                         date, a.id, e.action, e.old, e.new, e.source, e.at)
        }
    }

    /// 123456 → 124356: the third and fourth digits from the right swapped (a plausible typo).
    private static func swapDigits(_ cents: Int64) -> Int64 {
        var d = Array(String(cents))
        guard d.count >= 6 else { return cents + 9_000 }
        d.swapAt(d.count - 3, d.count - 4)
        let v = Int64(String(d))!
        return v == cents ? cents + 9_000 : v
    }

    /// "2026-12", day 3 → "2026-12-03 20:00:00" (SQLite's datetime('now') shape).
    private static func stamp(_ month: String, day: Int, hour: Int) -> String {
        String(format: "%@-%02d %02d:%02d:00", month, day, hour, (day * 7) % 60)
    }

    // ---------- goals and plan ----------

    /// Year-end goals from 2016 on, each set a little ahead of the previous year's actual path, so good market
    /// years are met and bad ones missed; plus the year under way and next year's.
    private static func insertGoalsAndPlan(_ L: LedgerService, totals: [String: Int64], last: String) throws {
        let lastYear = Int(last.prefix(4))!
        var goals: [AnnualGoal] = []
        for year in max(2016, Int(totals.keys.min()!.prefix(4))! + 1)...(lastYear + 1) {
            let prev = totals["\(year - 1)-12"] ?? totals[last]!
            let target = Double(prev) * 1.07 + yearlySavings(year)
            goals.append(AnnualGoal(year: year, cents: Int64((target / 500_000).rounded()) * 500_000))
        }
        try L.replaceGoals(goals)
        let recent = Int64(yearlySavings(lastYear).rounded())
        try L.saveSavingsPlan(SavingsPlan(
            yearlyReturn: 0.05, standardYearlyCents: recent,
            years: [PlanYear(year: lastYear + 2, regularCents: recent, lumpCents: -20_000_00, lumpMonth: 8), // a car
                    PlanYear(year: lastYear + 4, regularCents: recent + 2_000_00, lumpCents: 15_000_00, lumpMonth: 3)], // an inheritance
            horizonYears: 10))
    }
}

/// A small seeded generator, so the demo is the same every time it's built.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Uniform in (0, 1).
    mutating func uniform() -> Double { (Double(next() >> 11) + 0.5) / Double(1 << 53) }
    /// Standard normal (Box–Muller).
    mutating func normal() -> Double { sqrt(-2 * log(uniform())) * cos(2 * .pi * uniform()) }
}
