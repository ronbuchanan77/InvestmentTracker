// A thin wrapper over the SQLite that ships with macOS, shaped like the web app's server/db.js
// (run / get / all / tx) so the ledger logic ports across almost line for line.
import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A value bound to or read from SQLite.
public enum SQLValue: Equatable, Sendable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
}

public protocol SQLBindable { var sqlValue: SQLValue { get } }
extension Int: SQLBindable { public var sqlValue: SQLValue { .int(Int64(self)) } }
extension Int64: SQLBindable { public var sqlValue: SQLValue { .int(self) } }
extension Double: SQLBindable { public var sqlValue: SQLValue { .double(self) } }
extension String: SQLBindable { public var sqlValue: SQLValue { .text(self) } }
extension Bool: SQLBindable { public var sqlValue: SQLValue { .int(self ? 1 : 0) } }
extension SQLValue: SQLBindable { public var sqlValue: SQLValue { self } }
extension Optional: SQLBindable where Wrapped: SQLBindable {
    public var sqlValue: SQLValue { self?.sqlValue ?? .null }
}

/// One result row, read by column name.
public struct Row: Sendable {
    public let values: [String: SQLValue]
    public subscript(_ column: String) -> SQLValue { values[column] ?? .null }
    public func int(_ c: String) -> Int64? {
        switch self[c] { case .int(let v): return v; case .double(let d): return Int64(d); case .text(let s): return Int64(s); case .null: return nil }
    }
    public func string(_ c: String) -> String? {
        switch self[c] { case .text(let s): return s; case .int(let v): return String(v); case .double(let d): return String(d); case .null: return nil }
    }
}

public struct DatabaseError: LocalizedError, CustomStringConvertible {
    public let code: Int32
    public let message: String
    public var description: String { "SQLite error \(code): \(message)" }
    public var errorDescription: String? { description }
}

public final class Database: @unchecked Sendable {
    public let path: String
    private(set) var handle: OpaquePointer?
    private var depth = 0

    /// Opens (or creates) a database file. Use ":memory:" for tests.
    ///
    /// Read-only opens of a WAL-mode file with no `-wal` beside it (its app is closed, so nothing is writing) use
    /// SQLite's `immutable` mode: a read-only connection may not recreate the `-shm` file WAL reads need, so a plain
    /// read-only open fails with "unable to open". With a `-wal` present (its app is running), the normal open works.
    public init(path: String, readOnly: Bool = false) throws {
        self.path = path
        var flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        var target = path
        if readOnly, path != ":memory:", !FileManager.default.fileExists(atPath: path + "-wal") {
            var c = URLComponents(); c.scheme = "file"; c.path = path
            c.queryItems = [URLQueryItem(name: "immutable", value: "1")]
            if let uri = c.string { target = uri; flags |= SQLITE_OPEN_URI }
        }
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(target, &h, flags | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let h else {
            let msg = h.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(h)
            throw DatabaseError(code: rc, message: msg)
        }
        handle = h
        sqlite3_busy_timeout(h, 5000)
        if !readOnly { try exec("PRAGMA journal_mode = WAL;") }
        try exec("PRAGMA foreign_keys = ON;")
    }

    deinit { close() }

    public func close() {
        if let h = handle { sqlite3_close_v2(h); handle = nil }
    }

    private func error(_ rc: Int32) -> DatabaseError {
        DatabaseError(code: rc, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed")
    }

    /// Runs one or more statements with no parameters.
    public func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(err)
            throw DatabaseError(code: rc, message: msg)
        }
    }

    private func prepare(_ sql: String, _ params: [SQLBindable]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else { throw error(rc) }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            let r: Int32
            switch p.sqlValue {
            case .null: r = sqlite3_bind_null(stmt, idx)
            case .int(let v): r = sqlite3_bind_int64(stmt, idx, v)
            case .double(let d): r = sqlite3_bind_double(stmt, idx, d)
            case .text(let s): r = sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            }
            if r != SQLITE_OK { sqlite3_finalize(stmt); throw error(r) }
        }
        return stmt
    }

    private func readRow(_ stmt: OpaquePointer) -> Row {
        var values: [String: SQLValue] = [:]
        for i in 0..<sqlite3_column_count(stmt) {
            let name = String(cString: sqlite3_column_name(stmt, i))
            switch sqlite3_column_type(stmt, i) {
            case SQLITE_INTEGER: values[name] = .int(sqlite3_column_int64(stmt, i))
            case SQLITE_FLOAT: values[name] = .double(sqlite3_column_double(stmt, i))
            case SQLITE_NULL: values[name] = .null
            default: values[name] = .text(String(cString: sqlite3_column_text(stmt, i)))
            }
        }
        return Row(values: values)
    }

    /// Runs a statement; returns the number of rows changed.
    @discardableResult
    public func run(_ sql: String, _ params: SQLBindable...) throws -> Int {
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW { rc = sqlite3_step(stmt) }
        guard rc == SQLITE_DONE else { throw error(rc) }
        return Int(sqlite3_changes(handle))
    }

    public func all(_ sql: String, _ params: SQLBindable...) throws -> [Row] {
        try all(sql, params)
    }

    public func all(_ sql: String, _ params: [SQLBindable]) throws -> [Row] {
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var rows: [Row] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { rows.append(readRow(stmt)) }
            else if rc == SQLITE_DONE { break }
            else { throw error(rc) }
        }
        return rows
    }

    public func get(_ sql: String, _ params: SQLBindable...) throws -> Row? {
        try all(sql, params).first
    }

    /// Re-entrant transaction: a tx inside a tx joins the outer one, so several saves commit (or roll back) together.
    public func tx<T>(_ body: () throws -> T) throws -> T {
        if depth > 0 {
            depth += 1
            defer { depth -= 1 }
            return try body()
        }
        try exec("BEGIN IMMEDIATE")
        depth = 1
        defer { depth = 0 }
        do {
            let r = try body()
            try exec("COMMIT")
            return r
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// Copies this whole database into another file using SQLite's online backup API (includes un-checkpointed WAL pages).
    public func backup(to destination: Database) throws {
        guard let b = sqlite3_backup_init(destination.handle, "main", handle, "main") else {
            throw destination.error(sqlite3_errcode(destination.handle))
        }
        let rc = sqlite3_backup_step(b, -1)
        sqlite3_backup_finish(b)
        guard rc == SQLITE_DONE else { throw DatabaseError(code: rc, message: "backup failed") }
    }

    /// Writes a consistent, compacted copy of the database to `target` (which must not exist).
    public func vacuum(into target: String) throws {
        try run("VACUUM INTO ?", target)
    }
}
