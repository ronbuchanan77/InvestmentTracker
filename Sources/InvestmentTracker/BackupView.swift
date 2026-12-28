import AppKit
import InvestmentTrackerCore
import SwiftUI

struct BackupView: View {
    @Environment(AppModel.self) private var model
    @State private var pendingRestore: URL?
    @State private var notice: (text: String, file: URL)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Your ledger is one file on this Mac. Nothing is sent anywhere, so a backup file is your only copy if the disk fails. Backups made by the first version of Investment Tracker can't be restored into this one.")
                    .font(.callout).foregroundStyle(.secondary)

                if let notice {
                    HStack {
                        Label(notice.text, systemImage: "checkmark.circle")
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([notice.file]) }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.good.opacity(0.12)))
                }

                Card {
                    Text("Back up").font(.title3.weight(.semibold))
                    Text(statusText).foregroundStyle(model.backupStatus?.reminder == true ? Theme.warn : .secondary)
                    Button("Back Up…") {
                        if let url = model.backUpWithPanel() { notice = ("Backed up to \(url.lastPathComponent).", url) }
                    }
                    .buttonStyle(.borderedProminent)
                }

                Card {
                    Text("Restore").font(.title3.weight(.semibold))
                    Text("Choose a backup file (ledger_YYYYMMDD.db). It is checked for damage before anything is replaced, and your current ledger is saved first as a safety copy.")
                        .foregroundStyle(.secondary)
                    Button("Restore from Backup…") { pendingRestore = model.chooseRestoreFile() }
                }

                let copies = Backup.safetyCopies(in: LedgerLocation.backupsDir)
                if !copies.isEmpty {
                    Card {
                        Text("Safety copies").font(.title3.weight(.semibold))
                        Text("Made automatically before each restore and before a month is deleted. Restore one of these to undo either.")
                            .font(.callout).foregroundStyle(.secondary)
                        ForEach(copies, id: \.self) { f in
                            HStack {
                                Text(f.lastPathComponent).monospacedDigit()
                                Spacer()
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) }
                                    .buttonStyle(.link)
                            }
                        }
                    }
                }

                LabeledContent("Ledger file") {
                    Button(LedgerLocation.ledgerFile.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([LedgerLocation.ledgerFile])
                    }
                    .buttonStyle(.link)
                }
                .font(.callout)
            }
            .padding(20)
        }
        .navigationTitle("Backup & restore")
        .confirmationDialog(
            "Replace your ledger with “\(pendingRestore?.lastPathComponent ?? "")”?",
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            presenting: pendingRestore
        ) { file in
            Button("Replace Ledger", role: .destructive) {
                if let safety = model.restore(from: file) {
                    notice = ("Restored \(file.lastPathComponent). Your previous ledger was saved as \(safety.lastPathComponent).", safety)
                }
            }
        } message: { _ in
            Text("Everything in the current ledger is replaced by the backup. A safety copy of the current ledger is saved first.")
        }
    }

    /// The day of a stored UTC timestamp, in this Mac's time zone (an evening backup is still "today").
    private func localDay(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let d = f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return String(iso.prefix(10)) }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return day.string(from: d)
    }

    private var statusText: String {
        guard let s = model.backupStatus else { return "" }
        if let last = s.lastBackupAt {
            return "Last backup: \(localDay(last)) (\(s.daysSince ?? 0) day\(s.daysSince == 1 ? "" : "s") ago)."
        }
        return "No backup has been made yet."
    }
}

/// Shown across the top of every page except Backup once 30 days pass without a backup.
struct BackupReminder: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let s = model.backupStatus, s.reminder, model.section != .backup {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
                Text(s.lastBackupAt != nil ? "Your last backup was \(s.daysSince ?? 0) days ago."
                                           : "You have never backed up this ledger (\(s.daysSince ?? 0) days of data).")
                Spacer()
                Button("Back Up Now") { model.backUpWithPanel() }
            }
            .font(.system(size: 12))
            .padding(.horizontal, Theme.pagePadding).frame(height: 40)
            .background(Theme.warnSoft)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        }
    }
}
