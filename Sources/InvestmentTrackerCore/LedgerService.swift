// Ledger service: schema, month helpers, entry, editing, audit, reporting.
// A port of the web app's server/ledger.js. All money is integer cents; everything is local SQLite only.
// The schema is identical to the web app's, so a backup from either app restores into the other.
import Foundation

let SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts (
  id TEXT PRIMARY KEY,
  institution TEXT NOT NULL,
  name TEXT NOT NULL,
  alias TEXT,
  last4 TEXT,
  owner TEXT NOT NULL CHECK (owner IN ('Ron','Mel','Joint')),
  account_type TEXT NOT NULL,
  tax_bucket TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  snapshot_date TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS balances (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  snapshot_id INTEGER NOT NULL REFERENCES snapshots(id) ON DELETE CASCADE,
  account_id TEXT NOT NULL REFERENCES accounts(id),
  balance_cents INTEGER NOT NULL CHECK (balance_cents >= 0),
  source TEXT NOT NULL,
  original_cents INTEGER,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now')),
  UNIQUE (snapshot_id, account_id)
);
CREATE TABLE IF NOT EXISTS audit_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  snapshot_date TEXT NOT NULL,
  account_id TEXT NOT NULL,
  action TEXT NOT NULL,
  old_cents INTEGER,
  new_cents INTEGER,
  source TEXT,
  at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_audit ON audit_log (snapshot_date, account_id);
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
"""

let SEED: [(id: String, inst: String, name: String, owner: String, type: String, bucket: String, sort: Int)] = [
    ("SUNLIFE-DCPP", "Sun Life", "Sun Life DCPP", "Ron", "DCPP", "Registered", 10),
    ("SUNLIFE-DPSP", "Sun Life", "Sun Life DPSP", "Ron", "DPSP", "Registered", 11),
    ("SUNLIFE-RRSP", "Sun Life", "Sun Life RRSP", "Ron", "RRSP", "Registered", 12),
    ("SUNLIFE-NREG", "Sun Life", "Sun Life NREG", "Ron", "NREG", "Non-Registered", 13),
    ("MANULIFE-MEL-RRSP", "Manulife", "Mel - Manulife RRSP", "Mel", "RRSP", "Registered", 30),
    ("CASH-FOR-INVESTING", "Cash Pool", "Cash for Investing", "Joint", "Cash", "Non-Registered", 40),
]

public let EDITABLE_SETTINGS = ["checksum_tolerance_cents", "holder_ron", "holder_mel"]

// ---------- month helpers ----------

/// "2026-11" or "2026-11-30" → "2026-11". Throws for anything else.
public func normMonth(_ input: String) throws -> String {
    let parts = input.split(separator: "-", omittingEmptySubsequences: false)
    let ok = (parts.count == 2 || parts.count == 3)
        && parts[0].count == 4 && parts[1].count == 2 && (parts.count == 2 || parts[2].count == 2)
        && parts.allSatisfy { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    guard ok, let m = Int(parts[1]), (1...12).contains(m) else {
        throw LedgerError(400, "Invalid month \"\(input)\". Use YYYY-MM.")
    }
    return "\(parts[0])-\(parts[1])"
}

private func ym(_ month: String) throws -> (Int, Int) {
    let p = try normMonth(month).split(separator: "-").map { Int($0)! }
    return (p[0], p[1])
}
private func fmt(_ y: Int, _ m: Int) -> String { String(format: "%04d-%02d", y, m) }

/// Last day of the month, e.g. "2026-02" → "2026-02-28".
public func monthEnd(_ month: String) throws -> String {
    let (y, m) = try ym(month)
    let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
    let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
    return fmt(y, m) + String(format: "-%02d", days)
}

public func prevMonth(_ month: String) throws -> String {
    let (y, m) = try ym(month)
    return m == 1 ? fmt(y - 1, 12) : fmt(y, m - 1)
}

/// ISO timestamp in the same shape JavaScript's toISOString() writes ("2026-12-04T20:15:03.123Z").
public func isoNow(_ date: Date = Date()) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: date)
}
func parseISO(_ s: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

private func cleanCents(_ v: Int64) throws -> Int64 {
    guard v >= 0, v <= 10_000_000_000_000 else { throw LedgerError(400, "Amounts must be non-negative whole cents.") }
    return v
}

// ---------- service ----------

public final class LedgerService: @unchecked Sendable {
    public let db: Database

    public init(db: Database) throws {
        self.db = db
        try initSchema()
    }

    /// Opens (creating if needed) the ledger at `path`.
    public convenience init(path: String) throws {
        try self.init(db: Database(path: path))
    }

    func initSchema() throws {
        try db.exec(SCHEMA)
        let n = try db.get("SELECT COUNT(*) AS n FROM accounts")?.int("n") ?? 0
        if n == 0 {
            try db.tx {
                for s in SEED {
                    try db.run(
                        "INSERT INTO accounts (id, institution, name, owner, account_type, tax_bucket, sort_order) VALUES (?,?,?,?,?,?,?)",
                        s.id, s.inst, s.name, s.owner, s.type, s.bucket, s.sort)
                }
            }
        }
        if try db.get("SELECT 1 AS x FROM settings WHERE key='db_created_at'") == nil {
            try db.run("INSERT INTO settings (key, value) VALUES ('db_created_at', ?)", isoNow())
        }
    }

    private func getSnapshot(_ month: String, create: Bool) throws -> Row? {
        let date = try monthEnd(month)
        var s = try db.get("SELECT * FROM snapshots WHERE snapshot_date = ?", date)
        if s == nil && create {
            try db.run("INSERT INTO snapshots (snapshot_date) VALUES (?)", date)
            s = try db.get("SELECT * FROM snapshots WHERE snapshot_date = ?", date)
        }
        return s
    }

    @discardableResult
    private func requireAccount(_ id: String) throws -> Account {
        guard let r = try db.get("SELECT * FROM accounts WHERE id = ?", id) else {
            throw LedgerError(404, "Unknown account \"\(id)\".")
        }
        return Account(row: r)
    }

    private func balanceRow(_ snapId: Int64, _ accountId: String) throws -> Row? {
        try db.get("SELECT * FROM balances WHERE snapshot_id = ? AND account_id = ?", snapId, accountId)
    }

    // ---------- accounts ----------

    public func listAccounts() throws -> [Account] {
        try db.all("SELECT * FROM accounts ORDER BY active DESC, sort_order, name").map(Account.init(row:))
    }

    @discardableResult
    public func createAccount(_ b: NewAccount) throws -> Account {
        let institution = b.institution.trimmingCharacters(in: .whitespaces)
        let name = b.name.trimmingCharacters(in: .whitespaces)
        if institution.isEmpty || name.isEmpty { throw LedgerError(400, "Institution and name are required.") }
        if !OWNERS.contains(b.owner) { throw LedgerError(400, "Owner must be Ron, Mel or Joint.") }
        let number = (b.accountNumber ?? "").filter { !$0.isWhitespace }
        func slug(_ s: String) -> String {
            var out = "", dash = false
            for c in s.uppercased() {
                if (c.isASCII && (c.isLetter || c.isNumber)) { out.append(c); dash = false }
                else if !dash { out.append("-"); dash = true }
            }
            return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        let id = number.isEmpty ? "\(slug(institution))-\(slug(name))" : "\(slug(institution))-\(number)"
        if try db.get("SELECT 1 AS x FROM accounts WHERE id = ?", id) != nil {
            throw LedgerError(409, "That account is already registered.")
        }
        let type = (b.accountType ?? "").trimmingCharacters(in: .whitespaces)
        let bucket = (b.taxBucket ?? "").trimmingCharacters(in: .whitespaces)
        let maxSort = try db.get("SELECT COALESCE(MAX(sort_order),0) AS m FROM accounts")?.int("m") ?? 0
        try db.run(
            "INSERT INTO accounts (id, institution, name, last4, owner, account_type, tax_bucket, sort_order) VALUES (?,?,?,?,?,?,?,?)",
            id, institution, name, number.isEmpty ? nil : String(number.suffix(4)), b.owner,
            type.isEmpty ? "Other" : type, bucket.isEmpty ? "Non-Registered" : bucket, maxSort + 10)
        return try requireAccount(id)
    }

    @discardableResult
    public func updateAccount(_ id: String, _ b: AccountPatch) throws -> Account {
        try requireAccount(id)
        var sets: [String] = [], vals: [SQLBindable] = []
        func put(_ col: String, _ v: SQLBindable) { sets.append("\(col) = ?"); vals.append(v) }
        if let a = b.alias { let t = a.trimmingCharacters(in: .whitespaces); put("alias", t.isEmpty ? nil : t) }
        if let n0 = b.name {
            let n = n0.trimmingCharacters(in: .whitespaces)
            if n.isEmpty { throw LedgerError(400, "Name cannot be empty.") }
            put("name", n)
        }
        if let o = b.owner {
            if !OWNERS.contains(o) { throw LedgerError(400, "Owner must be Ron, Mel or Joint.") }
            put("owner", o)
        }
        if let t0 = b.taxBucket {
            let t = t0.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { throw LedgerError(400, "Tax bucket cannot be empty.") }
            put("tax_bucket", t)
        }
        if let a = b.active { put("active", a) }
        if let s = b.sortOrder { put("sort_order", s) }
        if !sets.isEmpty {
            _ = try db.all("UPDATE accounts SET \(sets.joined(separator: ", ")) WHERE id = ?", vals + [id])
        }
        return try requireAccount(id)
    }

    // ---------- snapshots / entry ----------

    public func listMonths() throws -> [MonthSummary] {
        try buildSeries().map {
            MonthSummary(month: $0.month, totalCents: $0.totalCents, accountCount: $0.accounts.count, incomplete: $0.incomplete)
        }
    }

    public func getMonth(_ month0: String) throws -> MonthData {
        let month = try normMonth(month0)
        let snap = try getSnapshot(month, create: false)
        let accounts = try listAccounts()
        let current = try snap.map { try db.all("SELECT * FROM balances WHERE snapshot_id = ?", $0.int("id")!) } ?? []
        let prevSnap = try getSnapshot(try prevMonth(month), create: false)
        let prev = try prevSnap.map {
            try db.all("SELECT account_id, balance_cents FROM balances WHERE snapshot_id = ?", $0.int("id")!)
        } ?? []
        let byAcc = Dictionary(current.map { ($0.string("account_id")!, $0) }, uniquingKeysWith: { a, _ in a })
        let prevBy = Dictionary(prev.map { ($0.string("account_id")!, $0.int("balance_cents")!) }, uniquingKeysWith: { a, _ in a })
        return MonthData(
            month: month, snapshotDate: try monthEnd(month), exists: snap != nil,
            rows: accounts.filter { $0.active || byAcc[$0.id] != nil }.map { a in
                let r = byAcc[a.id]
                let bal = r?.int("balance_cents"), orig = r?.int("original_cents")
                return MonthRow(
                    account: a, balanceCents: bal, source: r?.string("source"), originalCents: orig,
                    adjusted: r != nil && orig != nil && orig != bal,
                    updatedAt: r?.string("updated_at"), priorCents: prevBy[a.id])
            })
    }

    /// Saves one or more balances for a month (manual entry). Overwrites existing values and audits changes.
    @discardableResult
    public func saveBalances(_ month0: String, _ entries: [BalanceEntry], source: String = "manual") throws -> (month: String, saved: Int) {
        let month = try normMonth(month0)
        if !SOURCES.contains(source) { throw LedgerError(400, "Bad source.") }
        if entries.isEmpty { throw LedgerError(400, "No entries to save.") }
        let date = try monthEnd(month)
        return try db.tx {
            let snapId = try getSnapshot(month, create: true)!.int("id")!
            var saved = 0
            for e in entries {
                try requireAccount(e.accountId)
                let cents = try cleanCents(e.cents)
                if let existing = try balanceRow(snapId, e.accountId) {
                    let old = existing.int("balance_cents")!
                    if old != cents {
                        try db.run("UPDATE balances SET balance_cents = ?, source = ?, updated_at = datetime('now') WHERE id = ?",
                                   cents, source, existing.int("id")!)
                        try db.run("INSERT INTO audit_log (snapshot_date, account_id, action, old_cents, new_cents, source) VALUES (?,?,?,?,?,?)",
                                   date, e.accountId, "overwrite", old, cents, source)
                        saved += 1
                    }
                } else {
                    try db.run("INSERT INTO balances (snapshot_id, account_id, balance_cents, source) VALUES (?,?,?,?)",
                               snapId, e.accountId, cents, source)
                    try db.run("INSERT INTO audit_log (snapshot_date, account_id, action, new_cents, source) VALUES (?,?,?,?,?)",
                               date, e.accountId, "create", cents, source)
                    saved += 1
                }
            }
            return (month, saved)
        }
    }

    /// Adjusts a committed balance (REQ-19): keeps the first-ever value in original_cents.
    public func adjustBalance(_ month0: String, _ accountId: String, _ cents: Int64) throws {
        let month = try normMonth(month0)
        _ = try cleanCents(cents)
        guard let snap = try getSnapshot(month, create: false), let row = try balanceRow(snap.int("id")!, accountId) else {
            throw LedgerError(404, "No balance recorded for that account and month.")
        }
        let current = row.int("balance_cents")!
        try db.tx {
            let original = row.int("original_cents") ?? current
            if cents != current {
                try db.run("UPDATE balances SET balance_cents = ?, source = 'adjustment', original_cents = ?, updated_at = datetime('now') WHERE id = ?",
                           cents, original, row.int("id")!)
                try db.run("INSERT INTO audit_log (snapshot_date, account_id, action, old_cents, new_cents, source) VALUES (?,?,?,?,?,?)",
                           try monthEnd(month), accountId, "adjust", current, cents, "adjustment")
            }
        }
    }

    /// Deleting a balance never touches the account itself (REQ-19). An emptied month is removed.
    public func deleteBalance(_ month0: String, _ accountId: String) throws {
        let month = try normMonth(month0)
        guard let snap = try getSnapshot(month, create: false), let row = try balanceRow(snap.int("id")!, accountId) else {
            throw LedgerError(404, "No balance recorded for that account and month.")
        }
        let snapId = snap.int("id")!
        try db.tx {
            try db.run("DELETE FROM balances WHERE id = ?", row.int("id")!)
            try db.run("INSERT INTO audit_log (snapshot_date, account_id, action, old_cents, source) VALUES (?,?,?,?,?)",
                       try monthEnd(month), accountId, "delete", row.int("balance_cents"), row.string("source"))
            let left = try db.get("SELECT COUNT(*) AS n FROM balances WHERE snapshot_id = ?", snapId)?.int("n") ?? 0
            if left == 0 { try db.run("DELETE FROM snapshots WHERE id = ?", snapId) }
        }
    }

    public func getAudit(_ month: String, _ accountId: String) throws -> [AuditEntry] {
        try db.all(
            "SELECT action, old_cents AS oldCents, new_cents AS newCents, source, at FROM audit_log WHERE snapshot_date = ? AND account_id = ? ORDER BY id",
            try monthEnd(month), accountId
        ).map {
            AuditEntry(action: $0.string("action") ?? "", oldCents: $0.int("oldCents"), newCents: $0.int("newCents"),
                       source: $0.string("source"), at: $0.string("at") ?? "")
        }
    }

    // ---------- reporting ----------

    public func buildSeries() throws -> [SeriesPoint] {
        let rows = try db.all("""
            SELECT substr(s.snapshot_date,1,7) AS month, b.account_id AS accountId, b.balance_cents AS cents,
                   b.source AS source, b.original_cents AS originalCents,
                   a.name, a.alias, a.owner, a.tax_bucket AS bucket, a.institution, a.active
            FROM balances b
            JOIN snapshots s ON s.id = b.snapshot_id
            JOIN accounts a ON a.id = b.account_id
            ORDER BY s.snapshot_date, a.sort_order, a.name
            """)
        var months: [String] = []
        var byMonth: [String: [Row]] = [:]
        var firstMonth: [String: String] = [:]
        for r in rows {
            let m = r.string("month")!, id = r.string("accountId")!
            if byMonth[m] == nil { months.append(m) }
            byMonth[m, default: []].append(r)
            if firstMonth[id] == nil { firstMonth[id] = m }
        }
        let activeIds = try db.all("SELECT id FROM accounts WHERE active = 1").map { $0.string("id")! }

        var out: [SeriesPoint] = []
        var prevTotal: Int64? = nil
        for month in months {
            let items = byMonth[month]!
            func sumBy(_ key: String) -> [String: Int64] {
                items.reduce(into: [:]) { acc, r in acc[r.string(key) ?? "", default: 0] += r.int("cents")! }
            }
            let total = items.reduce(Int64(0)) { $0 + $1.int("cents")! }
            let present = Set(items.map { $0.string("accountId")! })
            let missing = activeIds.filter { id in
                !present.contains(id) && (firstMonth[id].map { $0 < month } ?? false)
            }
            out.append(SeriesPoint(
                month: month, totalCents: total,
                momCents: prevTotal.map { total - $0 },
                momPct: prevTotal.flatMap { $0 == 0 ? nil : Double(total - $0) / Double($0) },
                byOwner: sumBy("owner"), byBucket: sumBy("bucket"), byInstitution: sumBy("institution"),
                accounts: items.map { r in
                    let cents = r.int("cents")!, orig = r.int("originalCents")
                    return SeriesAccount(
                        id: r.string("accountId")!, name: r.string("alias") ?? r.string("name") ?? "",
                        owner: r.string("owner") ?? "", institution: r.string("institution") ?? "",
                        bucket: r.string("bucket") ?? "", cents: cents, adjusted: orig != nil && orig != cents)
                },
                missing: missing, incomplete: !missing.isEmpty))
            prevTotal = total
        }
        return out
    }

    // ---------- settings / backup bookkeeping ----------

    public func getSettings() throws -> [String: String] {
        Dictionary(try db.all("SELECT key, value FROM settings").map { ($0.string("key")!, $0.string("value") ?? "") },
                   uniquingKeysWith: { _, b in b })
    }

    public func setSetting(_ key: String, _ value: String) throws {
        try db.run("INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", key, value)
    }

    public func backupStatus(now: Date = Date()) throws -> BackupStatus {
        let s = try getSettings()
        let last = s["last_backup_at"].flatMap { $0.isEmpty ? nil : $0 }
        let ref = last ?? s["db_created_at"]
        let days = ref.flatMap(parseISO).map { Int((now.timeIntervalSince($0) / 86400).rounded(.down)) }
        return BackupStatus(lastBackupAt: last, daysSince: days, reminder: (days ?? -1) >= 30)
    }

    // ---------- capture commit ----------

    /// Atomically commits reviewed capture rows. An edited value keeps the parsed one as original_cents (REQ-13).
    @discardableResult
    public func commitScrape(_ month0: String, _ items: [CapturedEntry]) throws -> (month: String, created: Int, updated: Int, unchanged: Int) {
        let month = try normMonth(month0)
        if items.isEmpty { throw LedgerError(400, "Nothing to commit.") }
        let date = try monthEnd(month)
        return try db.tx {
            let snapId = try getSnapshot(month, create: true)!.int("id")!
            var created = 0, updated = 0, unchanged = 0
            for it in items {
                try requireAccount(it.accountId)
                let parsed = try cleanCents(it.parsedCents)
                let cents = try cleanCents(it.cents)
                let edited = cents != parsed
                let source = edited ? "adjustment" : "scrape"
                let original: Int64? = edited ? parsed : nil
                if let existing = try balanceRow(snapId, it.accountId) {
                    let old = existing.int("balance_cents")!
                    if old == cents && existing.int("original_cents") == original {
                        unchanged += 1
                    } else {
                        try db.run("UPDATE balances SET balance_cents = ?, source = ?, original_cents = ?, updated_at = datetime('now') WHERE id = ?",
                                   cents, source, original, existing.int("id")!)
                        try db.run("INSERT INTO audit_log (snapshot_date, account_id, action, old_cents, new_cents, source) VALUES (?,?,?,?,?,?)",
                                   date, it.accountId, "overwrite", old, cents, source)
                        updated += 1
                    }
                } else {
                    try db.run("INSERT INTO balances (snapshot_id, account_id, balance_cents, source, original_cents) VALUES (?,?,?,?,?)",
                               snapId, it.accountId, cents, source, original)
                    try db.run("INSERT INTO audit_log (snapshot_date, account_id, action, old_cents, new_cents, source) VALUES (?,?,?,?,?,?)",
                               date, it.accountId, "create", edited ? parsed : nil, cents, source)
                    created += 1
                }
            }
            return (month, created, updated, unchanged)
        }
    }

    /// Saves a whole month at once: typed balances plus portal-captured ones, in one transaction.
    @discardableResult
    public func saveMonth(_ month: String, manual: [BalanceEntry] = [], captured: [CapturedEntry] = []) throws -> (month: String, saved: Int) {
        if manual.isEmpty && captured.isEmpty { throw LedgerError(400, "No balances to save.") }
        return try db.tx {
            let m = manual.isEmpty ? 0 : try saveBalances(month, manual, source: "manual").saved
            var c = 0
            if !captured.isEmpty { let r = try commitScrape(month, captured); c = r.created + r.updated }
            return (try normMonth(month), m + c)
        }
    }

    /// Saves the capture settings (the web app's PUT /api/settings). nil leaves a value unchanged.
    public func saveSettings(toleranceCents: Int? = nil, holderRon: String? = nil, holderMel: String? = nil) throws {
        if let t = toleranceCents, !(0...100_000).contains(t) {
            throw LedgerError(400, "Tolerance must be a whole number of cents between 0 and 100000.")
        }
        let names = [("holder_ron", holderRon), ("holder_mel", holderMel)].compactMap { k, v in
            v.map { (k, $0.trimmingCharacters(in: .whitespaces)) }
        }
        if names.contains(where: { $0.1.isEmpty }) { throw LedgerError(400, "Names cannot be empty.") }
        try db.tx {
            if let t = toleranceCents { try setSetting("checksum_tolerance_cents", String(t)) }
            for (k, v) in names { try setSetting(k, v) }
        }
    }

    /// Moves an account to just before `targetId` in the display order (nil puts it last), as a drag and drop does.
    /// Active accounts always stay above inactive ones, so a drop past its group's edge lands at that edge.
    /// The new order is saved as distinct sort_order values (10, 20, 30...).
    public func moveAccount(_ id: String, before targetId: String?) throws {
        try db.tx {
            var list = try listAccounts()
            guard let i = list.firstIndex(where: { $0.id == id }) else { throw LedgerError(404, "Unknown account \"\(id)\".") }
            if targetId == id { return }
            let moving = list.remove(at: i)
            let at = targetId.flatMap { t in list.firstIndex { $0.id == t } } ?? list.count
            list.insert(moving, at: at)
            list = list.filter(\.active) + list.filter { !$0.active } // stays within its group
            for (n, a) in list.enumerated() where a.sortOrder != (n + 1) * 10 {
                try db.run("UPDATE accounts SET sort_order = ? WHERE id = ?", (n + 1) * 10, a.id)
            }
        }
    }

    /// Settings used by the capture engine, with defaults.
    public func captureConfig() throws -> (toleranceCents: Int, names: [String: String]) {
        let s = try getSettings()
        let tol = s["checksum_tolerance_cents"].flatMap { Int($0) } ?? 5
        return (tol, ["Ron": s["holder_ron"].flatMap { $0.isEmpty ? nil : $0 } ?? "RONALD BUCHANAN",
                      "Mel": s["holder_mel"].flatMap { $0.isEmpty ? nil : $0 } ?? "MELANIE BUCHANAN"])
    }
}
