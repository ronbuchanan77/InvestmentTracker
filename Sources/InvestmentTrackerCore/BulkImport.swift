// Bulk load of past balances (#19): export an empty CSV laid out for the accounts that are set up now, one row per
// month and one column per account; fill it in; load it back. Reading is all-or-nothing: any problem is listed and
// nothing is saved until the file is clean.
import Foundation

public enum BulkImport {
    /// Month rows pre-filled in a new template (the 12 months before the current one).
    public static let templateMonths = 12

    /// Column heading for each account: "Institution / Name (Owner)". Made unique with the account ID when two would match.
    public static func columnLabels(_ accounts: [Account]) -> [String: String] {
        let base = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, "\($0.institution) / \($0.displayName) (\($0.owner))") })
        var counts: [String: Int] = [:]
        for l in base.values { counts[l.lowercased(), default: 0] += 1 }
        return base.reduce(into: [:]) { out, kv in
            out[kv.key] = counts[kv.value.lowercased(), default: 0] > 1 ? "\(kv.value) [\(kv.key)]" : kv.value
        }
    }

    /// The empty template: a `Month` column, then one column per active account, in ledger order, and a blank row for
    /// each of `months` (oldest first).
    public static func template(accounts: [Account], months: [String]) -> String {
        let active = accounts.filter(\.active)
        let labels = columnLabels(active)
        var lines = [(["Month"] + active.map { labels[$0.id]! }).map(csvField).joined(separator: ",")]
        for m in months { lines.append(([m] + active.map { _ in "" }).joined(separator: ",")) }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// The months a new template starts with: the `templateMonths` before `current`, oldest first.
    public static func defaultMonths(before current: String) -> [String] {
        (1...templateMonths).reversed().map { Fmt.addMonths(current, -$0) }
    }

    static func csvField(_ s: String) -> String {
        s.contains(where: { ",\"\r\n".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    /// Splits CSV text into rows of fields (quotes, doubled quotes and line breaks inside quotes, CRLF, a leading BOM).
    /// Rows with every field empty are dropped.
    public static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false, wasQuoted = false
        let chars = Array(text.unicodeScalars.drop(while: { $0 == "\u{FEFF}" }).map(Character.init))
        var i = 0
        func endField() { row.append(wasQuoted ? field : field.trimmingCharacters(in: .whitespaces)); field = ""; wasQuoted = false }
        func endRow() { endField(); if row.contains(where: { !$0.isEmpty }) { rows.append(row) }; row = [] }
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" && field.trimmingCharacters(in: .whitespaces).isEmpty {
                quoted = true; wasQuoted = true; field = ""
            } else if c == "," { endField() }
            else if c == "\r\n" || c == "\n" || c == "\r" { endRow() }
            else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    private static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// "2021-03", "2021-03-31", "2021/03", "Mar 2021", "March-2021" → "2021-03"; nil if it isn't a month.
    public static func parseMonth(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        if let m = try? normMonth(s) { return m }
        let parts = s.split(whereSeparator: { " -.,".contains($0) }).map(String.init)
        guard parts.count == 2, parts[1].count == 4, let y = Int(parts[1]),
              let idx = monthNames.firstIndex(of: String(parts[0].lowercased().prefix(3))), parts[0].count >= 3 else { return nil }
        return LedgerMonths.make(y, idx + 1)
    }

    /// What loading a file would do. `errors` empty means it can be saved.
    public struct Plan: Equatable, Sendable {
        public var months: [(month: String, entries: [BalanceEntry])] = []
        public var errors: [String] = []
        /// Balances that would be added, changed (overwriting a different value) or are already as typed.
        public var added = 0, changed = 0, unchanged = 0
        public var entryCount: Int { months.reduce(0) { $0 + $1.entries.count } }
        public var canSave: Bool { errors.isEmpty && entryCount > 0 }

        public static func == (a: Plan, b: Plan) -> Bool {
            a.errors == b.errors && a.added == b.added && a.changed == b.changed && a.unchanged == b.unchanged
                && a.months.map(\.month) == b.months.map(\.month) && a.months.map(\.entries) == b.months.map(\.entries)
        }
    }

    static let maxErrors = 20
}

extension LedgerService {
    /// Checks a filled-in template against the ledger without saving anything.
    public func planBulkImport(_ csv: String, current: String = Fmt.currentMonth()) throws -> BulkImport.Plan {
        var plan = BulkImport.Plan()
        func fail(_ s: String) { if plan.errors.count < BulkImport.maxErrors { plan.errors.append(s) } else if plan.errors.count == BulkImport.maxErrors { plan.errors.append("…and more.") } }

        let rows = BulkImport.parseCSV(csv)
        guard let header = rows.first, header.count >= 2, header[0].lowercased() == "month" else {
            plan.errors = ["The first column of the first row must be “Month”. Use a template exported from this ledger."]
            return plan
        }
        let accounts = try listAccounts()
        let labels = BulkImport.columnLabels(accounts)
        var byLabel: [String: Account] = [:]
        for a in accounts { byLabel[labels[a.id]!.lowercased()] = a }
        // Columns headed by an account's ID, or by its plain name when only one account has it, work too.
        var byId = Dictionary(accounts.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        for (name, group) in Dictionary(grouping: accounts, by: { $0.displayName.lowercased() }) where group.count == 1 { byId[name] = group[0] }

        var columns: [Account?] = [nil]
        var seen = Set<String>()
        for (i, h) in header.enumerated().dropFirst() {
            let key = h.lowercased()
            guard let a = byLabel[key] ?? byId[key] else {
                fail("Column \(i + 1) “\(h)” isn't one of your accounts.")
                columns.append(nil); continue
            }
            if !seen.insert(a.id).inserted { fail("Column \(i + 1) “\(h)” repeats an account.") }
            columns.append(a)
        }

        var seenMonths = Set<String>()
        var perMonth: [String: [BalanceEntry]] = [:]
        for (r, row) in rows.dropFirst().enumerated() {
            let line = r + 2
            guard let month = BulkImport.parseMonth(row[0]) else { fail("Row \(line): “\(row[0])” isn't a month. Use YYYY-MM."); continue }
            if month > current { fail("Row \(line): \(month) is in the future."); continue }
            if !seenMonths.insert(month).inserted { fail("Row \(line): \(month) appears more than once."); continue }
            if row.count > columns.count { fail("Row \(line): more values than columns.") }
            var entries: [BalanceEntry] = []
            for (c, acct) in columns.enumerated().dropFirst() {
                guard c < row.count, !row[c].isEmpty, let acct else { continue }
                guard let cents = Fmt.parseCents(row[c]) else { fail("Row \(line), “\(header[c])”: “\(row[c])” isn't an amount."); continue }
                entries.append(BalanceEntry(accountId: acct.id, cents: cents))
            }
            if !entries.isEmpty { perMonth[month] = entries }
        }

        for month in perMonth.keys.sorted() {
            let entries = perMonth[month]!
            let existing = Dictionary(try getMonth(month).rows.compactMap { r in r.balanceCents.map { (r.account.id, $0) } },
                                      uniquingKeysWith: { a, _ in a })
            for e in entries {
                if let old = existing[e.accountId] { if old == e.cents { plan.unchanged += 1 } else { plan.changed += 1 } }
                else { plan.added += 1 }
            }
            plan.months.append((month, entries))
        }
        if plan.errors.isEmpty && plan.months.isEmpty { plan.errors = ["The file has no balances in it."] }
        return plan
    }

    /// Saves a clean plan: every month together, so a failure leaves the ledger as it was. Returns the number of balances added or changed.
    @discardableResult
    public func commitBulkImport(_ plan: BulkImport.Plan) throws -> Int {
        guard plan.canSave else { throw LedgerError(400, plan.errors.first ?? "Nothing to load.") }
        return try db.tx {
            try plan.months.reduce(0) { $0 + (try saveBalances($1.month, $1.entries, source: "manual").saved) }
        }
    }
}
