// Backup and restore. Backup files are plain ledger databases. Only ledgers made by this version (schema 2, with
// owners and institutions of the user's own) restore; the first version's files are refused with an explanation.
import Foundation

/// What the restore confirmation says about a backup.
public struct BackupSummary: Hashable, Sendable {
    public let date: Date
    /// "YYYY-MM" of the newest month with balances; nil if none are recorded.
    public let latestMonth: String?
    public let accountCount: Int
}

public enum Backup {
    /// Stamps in local time: "20261204" and "20261204213005". (The web app uses UTC, which names an evening
    /// backup after tomorrow; local dates read better.)
    public static func stamp(_ d: Date = Date()) -> String { format(d, "yyyyMMdd") }
    public static func stampFull(_ d: Date = Date()) -> String { format(d, "yyyyMMddHHmmss") }
    private static func format(_ d: Date, _ pattern: String) -> String { formatter(pattern).string(from: d) }
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f
    }
    public static func suggestedName(_ d: Date = Date()) -> String { "ledger_\(stamp(d)).db" }

    /// Writes a consistent copy of the live ledger to `target` (replacing it if present) and records the backup date.
    public static func backUp(_ ledger: LedgerService, to target: URL) throws {
        let fm = FileManager.default
        let temp = target.deletingLastPathComponent().appendingPathComponent(".backup-\(UUID().uuidString).db")
        defer { try? fm.removeItem(at: temp) }
        try ledger.db.vacuum(into: temp.path)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: target)
        }
        try ledger.setSetting("last_backup_at", isoNow())
    }

    /// Checks that `file` is an undamaged ledger database. Throws a LedgerError(400) explaining what's wrong.
    public static func validate(_ file: URL) throws {
        guard let h = FileHandle(forReadingAtPath: file.path) else { throw LedgerError(400, "Could not open that file.") }
        let header = (try? h.read(upToCount: 16)) ?? Data()
        try? h.close()
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        if size < 100 { throw LedgerError(400, "No database file received.") }
        guard header.prefix(15) == Data("SQLite format 3".utf8) else { throw LedgerError(400, "That file is not a SQLite database.") }
        let probe: Database
        do { probe = try Database(path: file.path, readOnly: true) }
        catch { throw LedgerError(400, "Could not read that file as a ledger database.") }
        defer { probe.close() }
        do {
            guard try probe.get("PRAGMA integrity_check")?.string("integrity_check") == "ok" else {
                throw LedgerError(400, "Integrity check failed. The file is damaged.")
            }
            let tables = Set(try probe.all("SELECT name FROM sqlite_master WHERE type='table'").compactMap { $0.string("name") })
            for t in ["accounts", "snapshots", "balances"] where !tables.contains(t) {
                throw LedgerError(400, "This does not look like a ledger backup (missing table \"\(t)\").")
            }
            if try isVersion1Ledger(probe) || !tables.contains("owners") || !tables.contains("institutions") {
                throw LedgerError(400, "This backup was made by an earlier version of Investment Tracker, which kept owners and institutions differently. It can't be restored into this version.")
            }
        } catch let e as LedgerError { throw e }
        catch { throw LedgerError(400, "Could not read that file as a ledger database.") }
    }

    /// Replaces the live ledger with `source` after validating it, keeping a safety copy of the current ledger first.
    /// Closes `current`; returns the newly opened ledger and the safety copy's location.
    /// If anything fails after the current ledger was closed, the original is reopened and the error rethrown.
    public static func restore(from source: URL, replacing current: LedgerService, backupsDir: URL) throws -> (ledger: LedgerService, safetyCopy: URL) {
        try validate(source)
        let fm = FileManager.default
        let live = URL(fileURLWithPath: current.db.path)
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        // A second restore within the same second (an immediate undo) must not collide with the first copy.
        let stamp = stampFull()
        var safety = backupsDir.appendingPathComponent("pre-restore_\(stamp).db")
        var n = 1
        while fm.fileExists(atPath: safety.path) {
            n += 1
            safety = backupsDir.appendingPathComponent("pre-restore_\(stamp)_\(n).db")
        }
        try current.db.vacuum(into: safety.path)

        // Stage the incoming file next to the live one so the final swap is a same-volume rename.
        let staged = live.deletingLastPathComponent().appendingPathComponent(".restore-\(UUID().uuidString).db")
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: source, to: staged)

        current.db.close() // the last connection closing checkpoints and removes -wal / -shm
        do {
            for ext in ["-wal", "-shm"] { try? fm.removeItem(atPath: live.path + ext) }
            _ = try fm.replaceItemAt(live, withItemAt: staged)
            for ext in ["-wal", "-shm"] { try? fm.removeItem(atPath: live.path + ext) }
            return (try LedgerService(path: live.path), safety)
        } catch {
            // Put the previous ledger back if the swap went wrong partway.
            if (try? Database(path: live.path, readOnly: true).get("PRAGMA integrity_check")) == nil {
                try? fm.removeItem(at: live)
                try? fm.copyItem(at: safety, to: live)
            }
            throw error
        }
    }

    /// Deletes a month's balances after saving a safety copy of the ledger as it was. Returns the copy's location.
    /// If the copy can't be saved, nothing is deleted.
    public static func deleteMonth(_ month: String, from ledger: LedgerService, backupsDir: URL) throws -> URL {
        guard try ledger.getMonth(month).exists else {
            throw LedgerError(404, "Nothing is recorded for \(Fmt.monthLabel(month)).")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let name = "pre-delete_\(stampFull())"
        var safety = backupsDir.appendingPathComponent("\(name).db"), n = 1
        while fm.fileExists(atPath: safety.path) {
            n += 1
            safety = backupsDir.appendingPathComponent("\(name)_\(n).db")
        }
        try ledger.db.vacuum(into: safety.path)
        try ledger.deleteMonth(month)
        return safety
    }

    /// Safety copies made before restores and month deletions, newest first.
    /// "28 Dec 2026, 12:34", in local time.
    public static func dateLabel(_ d: Date) -> String { format(d, "d MMM yyyy, HH:mm") }

    /// Which action a safety copy was made before: "pre-restore_" or "pre-delete_" in its name.
    private static func safetyCopyKind(_ file: URL) -> (prefix: String, label: String)? {
        let name = file.deletingPathExtension().lastPathComponent
        if name.hasPrefix("pre-restore_") { return ("pre-restore_", "Before restore") }
        if name.hasPrefix("pre-delete_") { return ("pre-delete_", "Before deleting a month") }
        return nil
    }

    /// When a safety copy was made, read from its name; nil for any other file.
    public static func safetyCopyDate(_ file: URL) -> Date? {
        guard let kind = safetyCopyKind(file) else { return nil }
        let name = file.deletingPathExtension().lastPathComponent
        return formatter("yyyyMMddHHmmss").date(from: String(name.dropFirst(kind.prefix.count).prefix(14)))
    }

    /// "Before restore, 28 Dec 2026, 12:34" for a safety copy, else the file's name.
    public static func safetyCopyLabel(_ file: URL) -> String {
        guard let kind = safetyCopyKind(file), let date = safetyCopyDate(file) else { return file.lastPathComponent }
        return "\(kind.label), \(dateLabel(date))"
    }

    /// Checks `file` and reads what the restore confirmation names. A safety copy is dated by its name, any other
    /// backup by when the file was last written.
    public static func summary(of file: URL) throws -> BackupSummary {
        try validate(file)
        let written = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        let db = try Database(path: file.path, readOnly: true)
        defer { db.close() }
        let latest = try db.get("SELECT MAX(substr(s.snapshot_date,1,7)) AS month FROM balances b JOIN snapshots s ON s.id = b.snapshot_id")
        let accounts = try db.get("SELECT COUNT(*) AS n FROM accounts")
        return BackupSummary(date: safetyCopyDate(file) ?? written ?? Date(), latestMonth: latest?.string("month"),
                             accountCount: Int(accounts?.int("n") ?? 0))
    }

    public static func restoreMessage(_ s: BackupSummary, unsavedChanges: Bool) -> String {
        let month = s.latestMonth.map(Fmt.monthLabel) ?? "none"
        let accounts = "\(s.accountCount) account\(s.accountCount == 1 ? "" : "s")"
        var text = "Backup from \(dateLabel(s.date)). Latest month: \(month). \(accounts).\n"
            + "Everything in the current ledger is replaced by the backup. A safety copy of the current ledger is saved first."
        if unsavedChanges { text += "\nYour unsaved changes will be discarded." }
        return text
    }

    public static func safetyCopies(in dir: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        // By the time after the "pre-…_" prefix, so the two kinds are listed together.
        func when(_ u: URL) -> Substring { u.deletingPathExtension().lastPathComponent.drop { $0 != "_" } }
        return files.filter { $0.pathExtension == "db" }.sorted { when($0) > when($1) }
    }
}
