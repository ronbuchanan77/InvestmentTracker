// Ledger service: schema, month helpers, owners, institutions, accounts, entry, editing, audit, reporting.
// Started as a port of the web app's server/ledger.js. All money is integer cents; everything is local SQLite only.
// Schema version 2 (issue #2): owners, institutions and portal sign-ins are the user's own data rather than built in,
// and accounts refer to them by ID, so a rename carries to every account and month.
import Foundation

/// The schema version this build writes (PRAGMA user_version).
public let SCHEMA_VERSION: Int64 = 2

let SCHEMA = """
CREATE TABLE IF NOT EXISTS owners (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  full_name TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS institutions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  portal_url TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS sign_ins (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  institution_id INTEGER NOT NULL REFERENCES institutions(id) ON DELETE CASCADE,
  login_id TEXT,
  owner_id INTEGER REFERENCES owners(id) ON DELETE SET NULL,
  sort_order INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS accounts (
  id TEXT PRIMARY KEY,
  institution_id INTEGER NOT NULL REFERENCES institutions(id),
  owner_id INTEGER NOT NULL REFERENCES owners(id),
  name TEXT NOT NULL,
  alias TEXT,
  last4 TEXT,
  match_text TEXT,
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

/// Accounts with their owner's and institution's names, which the rest of the app reads as `owner` / `institution`.
let ACCOUNT_SELECT = """
SELECT a.*, i.name AS institution, o.name AS owner
FROM accounts a JOIN institutions i ON i.id = a.institution_id JOIN owners o ON o.id = a.owner_id
"""

public let EDITABLE_SETTINGS = ["checksum_tolerance_cents"]
/// Set once the first-run setup assistant has been finished or skipped.
public let SETUP_DONE_KEY = "setup_done"

/// A ledger written by the first version of the app (owners and institutions stored as text on each account).
/// This version starts from a new, empty database instead of converting one (issue #2).
func isVersion1Ledger(_ db: Database) throws -> Bool {
    try db.all("PRAGMA table_info(accounts)").contains { $0.string("name") == "owner" }
}

/// Trims and collapses inner whitespace; nil when nothing is left.
func cleanText(_ s: String?) -> String? {
    guard let s else { return nil }
    let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return t.isEmpty ? nil : t
}

/// Accepts "example.com/login" or a full http(s) URL; returns the URL to store, or nil for an empty one.
public func normalizePortalURL(_ input: String?) throws -> String? {
    guard var t = cleanText(input)?.replacingOccurrences(of: " ", with: "") else { return nil }
    if !t.lowercased().hasPrefix("http://") && !t.lowercased().hasPrefix("https://") { t = "https://" + t }
    guard let c = URLComponents(string: t), let host = c.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else {
        throw LedgerError(400, "Enter the portal's web address, like https://www.example.com/sign-in.")
    }
    return t
}

/// The last four digits of a match text that holds an account number, for the "····1234" shown beside a name.
func last4(of matchText: String?) -> String? {
    let digits = (matchText ?? "").filter { $0.isASCII && $0.isNumber }
    return digits.count >= 4 ? String(digits.suffix(4)) : nil
}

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
        if try isVersion1Ledger(db) {
            throw LedgerError(400, "This ledger was made by an earlier version of Investment Tracker, which this version can't open.")
        }
        try db.exec(SCHEMA)
        // Early version 2 ledgers had an account type beside the tax bucket; it was dropped as redundant.
        if try db.all("PRAGMA table_info(accounts)").contains(where: { $0.string("name") == "account_type" }) {
            try db.exec("ALTER TABLE accounts DROP COLUMN account_type;")
        }
        try db.exec("PRAGMA user_version = \(SCHEMA_VERSION);")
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
        guard let r = try db.get(ACCOUNT_SELECT + " WHERE a.id = ?", id) else {
            throw LedgerError(404, "Unknown account \"\(id)\".")
        }
        return Account(row: r)
    }

    private func balanceRow(_ snapId: Int64, _ accountId: String) throws -> Row? {
        try db.get("SELECT * FROM balances WHERE snapshot_id = ? AND account_id = ?", snapId, accountId)
    }

    private func nextSort(_ table: String) throws -> Int {
        Int(try db.get("SELECT COALESCE(MAX(sort_order),0) AS m FROM \(table)")?.int("m") ?? 0) + 10
    }

    // ---------- owners ----------

    public func listOwners() throws -> [Owner] {
        try db.all("""
            SELECT o.*, (SELECT COUNT(*) FROM accounts a WHERE a.owner_id = o.id) AS account_count
            FROM owners o ORDER BY o.sort_order, o.id
            """).map(Owner.init(row:))
    }

    private func requireOwner(_ id: Int64) throws -> Owner {
        guard let o = try listOwners().first(where: { $0.id == id }) else { throw LedgerError(404, "That owner no longer exists.") }
        return o
    }

    private func ownerNameFree(_ name: String, except id: Int64? = nil) throws {
        if let r = try db.get("SELECT id FROM owners WHERE name = ? COLLATE NOCASE", name), r.int("id") != id {
            throw LedgerError(409, "There is already an owner called \(name).")
        }
    }

    @discardableResult
    public func createOwner(name: String, fullName: String? = nil) throws -> Owner {
        guard let n = cleanText(name) else { throw LedgerError(400, "Enter the owner's name.") }
        try ownerNameFree(n)
        try db.run("INSERT INTO owners (name, full_name, sort_order) VALUES (?,?,?)", n, cleanText(fullName), try nextSort("owners"))
        return try requireOwner(try db.get("SELECT last_insert_rowid() AS id")!.int("id")!)
    }

    /// nil leaves a field as is; an empty full name clears it.
    @discardableResult
    public func updateOwner(_ id: Int64, name: String? = nil, fullName: String? = nil) throws -> Owner {
        _ = try requireOwner(id)
        if let name {
            guard let n = cleanText(name) else { throw LedgerError(400, "An owner's name can't be empty.") }
            try ownerNameFree(n, except: id)
            try db.run("UPDATE owners SET name = ? WHERE id = ?", n, id)
        }
        if let fullName { try db.run("UPDATE owners SET full_name = ? WHERE id = ?", cleanText(fullName), id) }
        return try requireOwner(id)
    }

    /// Refused while any account belongs to the owner: move those accounts to someone else first.
    /// Sign-ins that named this owner stay, without an owner.
    public func deleteOwner(_ id: Int64) throws {
        let o = try requireOwner(id)
        if o.accountCount > 0 {
            throw LedgerError(409, "\(o.name) still owns \(o.accountCount) account\(o.accountCount == 1 ? "" : "s"). Give \(o.accountCount == 1 ? "it" : "them") another owner on the Accounts tab first.")
        }
        try db.run("DELETE FROM owners WHERE id = ?", id)
    }

    // ---------- institutions and sign-ins ----------

    public func listInstitutions() throws -> [Institution] {
        let signIns = try db.all("""
            SELECT s.*, o.name AS owner_name FROM sign_ins s LEFT JOIN owners o ON o.id = s.owner_id
            ORDER BY s.sort_order, s.id
            """).map(SignIn.init(row:))
        let byInst = Dictionary(grouping: signIns, by: \.institutionId)
        return try db.all("""
            SELECT i.*, (SELECT COUNT(*) FROM accounts a WHERE a.institution_id = i.id) AS account_count
            FROM institutions i ORDER BY i.sort_order, i.id
            """).map { Institution(row: $0, signIns: byInst[$0.int("id") ?? 0] ?? []) }
    }

    private func requireInstitution(_ id: Int64) throws -> Institution {
        guard let i = try listInstitutions().first(where: { $0.id == id }) else { throw LedgerError(404, "That institution no longer exists.") }
        return i
    }

    private func institutionNameFree(_ name: String, except id: Int64? = nil) throws {
        if let r = try db.get("SELECT id FROM institutions WHERE name = ? COLLATE NOCASE", name), r.int("id") != id {
            throw LedgerError(409, "There is already an institution called \(name).")
        }
    }

    @discardableResult
    public func createInstitution(name: String, portalURL: String? = nil) throws -> Institution {
        guard let n = cleanText(name) else { throw LedgerError(400, "Enter the institution's name.") }
        try institutionNameFree(n)
        let url = try normalizePortalURL(portalURL)
        try db.run("INSERT INTO institutions (name, portal_url, sort_order) VALUES (?,?,?)", n, url, try nextSort("institutions"))
        return try requireInstitution(try db.get("SELECT last_insert_rowid() AS id")!.int("id")!)
    }

    /// nil leaves a field as is; an empty portal URL removes the portal.
    @discardableResult
    public func updateInstitution(_ id: Int64, name: String? = nil, portalURL: String? = nil) throws -> Institution {
        _ = try requireInstitution(id)
        if let name {
            guard let n = cleanText(name) else { throw LedgerError(400, "An institution's name can't be empty.") }
            try institutionNameFree(n, except: id)
            try db.run("UPDATE institutions SET name = ? WHERE id = ?", n, id)
        }
        if let portalURL { try db.run("UPDATE institutions SET portal_url = ? WHERE id = ?", try normalizePortalURL(portalURL), id) }
        return try requireInstitution(id)
    }

    /// Refused while any account is held there. Its sign-ins go with it.
    public func deleteInstitution(_ id: Int64) throws {
        let i = try requireInstitution(id)
        if i.accountCount > 0 {
            throw LedgerError(409, "\(i.name) still holds \(i.accountCount) account\(i.accountCount == 1 ? "" : "s"). Move \(i.accountCount == 1 ? "it" : "them") to another institution on the Accounts tab first.")
        }
        try db.tx {
            try db.run("DELETE FROM sign_ins WHERE institution_id = ?", id)
            try db.run("DELETE FROM institutions WHERE id = ?", id)
        }
    }

    @discardableResult
    public func addSignIn(institutionId: Int64, loginId: String? = nil, ownerId: Int64? = nil) throws -> SignIn {
        _ = try requireInstitution(institutionId)
        if let ownerId { _ = try requireOwner(ownerId) }
        try db.run("INSERT INTO sign_ins (institution_id, login_id, owner_id, sort_order) VALUES (?,?,?,?)",
                   institutionId, cleanText(loginId)?.replacingOccurrences(of: " ", with: ""), ownerId, try nextSort("sign_ins"))
        let id = try db.get("SELECT last_insert_rowid() AS id")!.int("id")!
        return try requireInstitution(institutionId).signIns.first { $0.id == id }!
    }

    /// Replaces a sign-in's login ID and owner (nil owner: anyone's login).
    public func updateSignIn(_ id: Int64, loginId: String?, ownerId: Int64?) throws {
        guard try db.get("SELECT 1 AS x FROM sign_ins WHERE id = ?", id) != nil else { throw LedgerError(404, "That sign-in no longer exists.") }
        if let ownerId { _ = try requireOwner(ownerId) }
        try db.run("UPDATE sign_ins SET login_id = ?, owner_id = ? WHERE id = ?",
                   cleanText(loginId)?.replacingOccurrences(of: " ", with: ""), ownerId, id)
    }

    public func deleteSignIn(_ id: Int64) throws {
        try db.run("DELETE FROM sign_ins WHERE id = ?", id)
    }

    // ---------- accounts ----------

    public func listAccounts() throws -> [Account] {
        try db.all(ACCOUNT_SELECT + " ORDER BY a.active DESC, a.sort_order, a.name").map(Account.init(row:))
    }

    /// Two accounts at one institution can't share a match text: a captured balance must find one account. Numbers
    /// also clash when one ends the other ("1111" and "4441111"), since a number finds any longer one ending in it.
    private func matchTextFree(_ text: String?, institutionId: Int64, except id: String? = nil) throws {
        guard let t = text else { return }
        let key = matchKey(t)
        if let clash = try listAccounts().first(where: {
            guard $0.id != id, $0.institutionId == institutionId, let other = $0.matchText.map(matchKey) else { return false }
            return matchTextsClash(key, other)
        }) {
            let same = clash.matchText.map(matchKey) == key
            throw LedgerError(409, same
                ? "\(clash.displayName) at \(clash.institution) already uses \"\(t)\" to be found on the portal page."
                : "\"\(t)\" would also find \(clash.displayName) at \(clash.institution), whose number ends the same way. Enter more of the number.")
        }
    }

    @discardableResult
    public func createAccount(_ b: NewAccount) throws -> Account {
        guard let name = cleanText(b.name) else { throw LedgerError(400, "Enter the account's name.") }
        _ = try requireInstitution(b.institutionId)
        _ = try requireOwner(b.ownerId)
        let match = cleanText(b.matchText)
        try matchTextFree(match, institutionId: b.institutionId)
        if try db.get("SELECT 1 AS x FROM accounts WHERE institution_id = ? AND owner_id = ? AND name = ? COLLATE NOCASE",
                      b.institutionId, b.ownerId, name) != nil {
            throw LedgerError(409, "That owner already has an account called \(name) there.")
        }
        let id = UUID().uuidString
        try db.run(
            "INSERT INTO accounts (id, institution_id, owner_id, name, last4, match_text, tax_bucket, sort_order) VALUES (?,?,?,?,?,?,?,?)",
            id, b.institutionId, b.ownerId, name, last4(of: match), match,
            cleanText(b.taxBucket) ?? "Unassigned", try nextSort("accounts"))
        return try requireAccount(id)
    }

    @discardableResult
    public func updateAccount(_ id: String, _ b: AccountPatch) throws -> Account {
        let current = try requireAccount(id)
        var sets: [String] = [], vals: [SQLBindable] = []
        func put(_ col: String, _ v: SQLBindable) { sets.append("\(col) = ?"); vals.append(v) }
        if let a = b.alias { put("alias", cleanText(a)) }
        if let n0 = b.name {
            guard let n = cleanText(n0) else { throw LedgerError(400, "Name cannot be empty.") }
            put("name", n)
        }
        if let o = b.ownerId { _ = try requireOwner(o); put("owner_id", o) }
        if let i = b.institutionId { _ = try requireInstitution(i); put("institution_id", i) }
        if let t0 = b.taxBucket {
            guard let t = cleanText(t0) else { throw LedgerError(400, "Tax bucket cannot be empty.") }
            put("tax_bucket", t)
        }
        if b.matchText != nil || b.institutionId != nil {
            let match = b.matchText.map(cleanText) ?? current.matchText
            try matchTextFree(match, institutionId: b.institutionId ?? current.institutionId, except: id)
            put("match_text", match)
            put("last4", last4(of: match))
        }
        if let a = b.active { put("active", a) }
        if let s = b.sortOrder { put("sort_order", s) }
        if !sets.isEmpty {
            _ = try db.all("UPDATE accounts SET \(sets.joined(separator: ", ")) WHERE id = ?", vals + [id])
        }
        return try requireAccount(id)
    }

    /// Only for an account entered by mistake: one with any balance is made inactive instead, so history stays.
    public func deleteAccount(_ id: String) throws {
        try db.tx {
            let a = try requireAccount(id)
            if try db.get("SELECT 1 AS x FROM balances WHERE account_id = ?", id) != nil {
                throw LedgerError(409, "\(a.displayName) has balances recorded, so it can't be deleted. Turn off Active instead.")
            }
            try db.run("DELETE FROM accounts WHERE id = ?", id)
        }
    }

    // ---------- first-run setup ----------

    /// True until the setup assistant is finished or skipped on this ledger.
    public func needsSetup() throws -> Bool {
        try db.get("SELECT 1 AS x FROM settings WHERE key = ?", SETUP_DONE_KEY) == nil
    }

    public func markSetupDone() throws { try setSetting(SETUP_DONE_KEY, isoNow()) }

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

    /// Deletes every balance of a month, all or nothing, and with them the month. The app calls this through
    /// Backup.deleteMonth, which saves a safety copy first.
    func deleteMonth(_ month: String) throws {
        try db.tx {
            let ids = try getMonth(month).rows.filter { $0.balanceCents != nil }.map(\.id)
            for id in ids { try deleteBalance(month, id) }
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
                   a.name, a.alias, o.name AS owner, a.tax_bucket AS bucket, i.name AS institution, a.active
            FROM balances b
            JOIN snapshots s ON s.id = b.snapshot_id
            JOIN accounts a ON a.id = b.account_id
            JOIN owners o ON o.id = a.owner_id
            JOIN institutions i ON i.id = a.institution_id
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

    /// Saves a month's typed balances and portal-captured ones in one transaction. A typed amount that replaces a
    /// recorded one is an adjustment, as in the Ledger table.
    @discardableResult
    public func saveMonth(_ month: String, manual: [BalanceEntry] = [], captured: [CapturedEntry] = []) throws -> (month: String, saved: Int) {
        if manual.isEmpty && captured.isEmpty { throw LedgerError(400, "No balances to save.") }
        return try db.tx {
            let m = manual.isEmpty ? 0 : try saveLedgerEdits(month, manual)
            var c = 0
            if !captured.isEmpty { let r = try commitScrape(month, captured); c = r.created + r.updated }
            return (try normMonth(month), m + c)
        }
    }

    /// Saves the capture settings. nil leaves a value unchanged.
    public func saveSettings(toleranceCents: Int? = nil) throws {
        if let t = toleranceCents, !(0...100_000).contains(t) {
            throw LedgerError(400, "Tolerance must be a whole number of cents between 0 and 100000.")
        }
        if let t = toleranceCents { try setSetting("checksum_tolerance_cents", String(t)) }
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

    /// Settings used by the capture engine, with defaults: the sum check tolerance, and each owner's name as
    /// statements print it (owners without one are left out), in owner order.
    public func captureConfig() throws -> (toleranceCents: Int, names: HolderNames) {
        let s = try getSettings()
        let tol = s["checksum_tolerance_cents"].flatMap { Int($0) } ?? 5
        return (tol, try listOwners().compactMap { o in o.fullName.map { (o.name, $0) } })
    }
}
