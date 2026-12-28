import AppKit
import InvestmentTrackerCore
import SwiftUI

/// Committed balances for one month, with where each number came from. Every balance is a field:
/// typed amounts are held until Save Changes (or dropped by Revert), then saved together.
struct LedgerView: View {
    @Environment(AppModel.self) private var model
    @State private var data: MonthData?
    @State private var historyFor: String?
    @State private var justSaved = false
    @State private var deletingMonth: String?
    @FocusState private var saveFocused: Bool
    /// The box Tab left for Save Changes, for Shift-Tab to return to.
    @State private var lastBox: NSView?

    var body: some View {
        detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Ledger")
        .task(id: "\(model.ledgerMonth)|\(model.revision)") { data = model.month(model.ledgerMonth) }
        .onChange(of: model.ledgerMonth) { justSaved = false }
        .confirmationDialog(
            "Delete all balances for \(deletingMonth.map(Fmt.monthLabel) ?? "")?",
            isPresented: Binding(get: { deletingMonth != nil }, set: { if !$0 { deletingMonth = nil } }),
            presenting: deletingMonth
        ) { month in
            Button("Delete \(Fmt.monthLabel(month))", role: .destructive) {
                justSaved = false
                model.deleteMonth(month)
            }
        } message: { _ in
            Text("You can't undo this. A safety copy is saved first.")
        }
        .modifier(BulkImportConfirmation())
    }

    /// The shown month's unsaved edits, by account ID.
    private var drafts: [String: String] { model.ledgerDrafts[model.ledgerMonth] ?? [:] }

    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ledger · snapshot \(data?.snapshotDate ?? "—")").font(.system(size: 13)).foregroundStyle(Theme.muted)
                    Text(Fmt.monthLabel(model.ledgerMonth)).font(.system(size: 24, weight: .semibold)).tracking(-0.4)
                }
                Spacer()
                BulkLoadMenu()
                monthSelector
            }

            if let notice = model.saveNotice { SaveNotice(text: notice) }

            if let data, data.exists {
                let plan = planLedgerEdits(rows: data.rows, drafts: drafts)
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Balances").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("\(plan.recordedCount) accounts").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        Button("Delete \(Fmt.monthLabel(model.ledgerMonth))…") { deletingMonth = model.ledgerMonth }
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                    Divider()
                    table(data, plan).fitTableToRows().padding(.horizontal, 12).padding(.top, 8)
                    HStack {
                        Text("Total").font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text(Fmt.money(plan.totalCents)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                }
                .cardBackground()
                saveBar(plan)
            } else if data != nil {
                ContentUnavailableView("Nothing recorded for \(Fmt.monthLabel(model.ledgerMonth)) yet", systemImage: "tray")
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                    .cardBackground()
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.pagePadding)
        .frame(maxWidth: 1240)
    }

    /// Year + month pickers and a Current button (#5). Offers every month from the first recorded one to today.
    private var monthSelector: some View {
        let range = LedgerMonths(recorded: model.series.map(\.month), current: Fmt.currentMonth())
        let year = LedgerMonths.year(model.ledgerMonth)
        let mo = LedgerMonths.monthNumber(model.ledgerMonth)
        return HStack(spacing: 6) {
            Picker("Year", selection: Binding(get: { year }, set: { model.ledgerMonth = range.selecting(year: $0, from: model.ledgerMonth) })) {
                ForEach(range.years, id: \.self) { Text(String($0)).tag($0) }
            }
            .labelsHidden().fixedSize()
            .accessibilityLabel("Year")
            Picker("Month", selection: Binding(get: { mo }, set: { model.ledgerMonth = LedgerMonths.make(year, $0) })) {
                ForEach(range.months(in: year), id: \.self) { m in
                    Text(Fmt.monthLabel(LedgerMonths.make(year, m)).prefix(3)).tag(m)
                }
            }
            .labelsHidden().fixedSize()
            .accessibilityLabel("Month")
            Button("Current") { model.ledgerMonth = range.current }
                .disabled(model.ledgerMonth == range.current)
                .help("Show this month")
        }
    }

    /// A balance cell's text: what was typed, else the recorded amount.
    private func cellText(_ r: MonthRow) -> Binding<String> {
        let month = model.ledgerMonth
        let saved = r.balanceCents.map { Fmt.money($0) } ?? ""
        return Binding(
            get: { model.ledgerDrafts[month]?[r.id] ?? saved },
            set: { t in
                justSaved = false
                model.editLedger(r, t)
            })
    }

    private func table(_ data: MonthData, _ plan: LedgerEditPlan) -> some View {
        let changed = Set(plan.changes.map(\.accountId))
        let accounts = data.rows.map(\.account)
        return Table(data.rows) {
            TableColumn("Institution") { r in InstitutionPill(r.account.institution) }
                .width(min: 80, ideal: 100)
            TableColumn("Account") { r in
                HStack(spacing: 4) {
                    Text(r.account.displayName)
                    if let l4 = r.account.last4, !r.account.displayName.contains(l4) { Text("····\(l4)").foregroundStyle(.secondary) }
                    if !r.account.active { Text("inactive").font(.caption).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
            }
            .width(min: 150, ideal: 190)
            TableColumn("Owner") { r in
                Text(r.account.owner).fontWeight(.semibold).foregroundStyle(Theme.ownerText(r.account.owner))
            }
            .width(50)
            TableColumn("Tax bucket") { r in Text(r.account.taxBucket) }
                .width(min: 90, ideal: 100)
            TableColumn("Balance") { r in
                HStack {
                    Spacer(minLength: 0)
                    MoneyField(text: cellText(r), label: "Balance for \(r.account.spokenName(among: accounts))",
                               prompt: r.balanceCents == nil ? "Missing" : nil,
                               invalid: plan.invalid.contains(r.id), width: 140, pastLast: focusSave)
                }
            }
            .width(min: 130, ideal: 150)
            TableColumn("Status") { r in
                if plan.negative.contains(r.id) {
                    Badge("Negative", warn: true).help(Fmt.negativeBalanceMessage)
                } else if plan.invalid.contains(r.id) {
                    Badge("Not a number", warn: true).help("Enter a number like 12,345.67 (no negatives).")
                } else if changed.contains(r.id) {
                    Badge("Edited", warn: true).help("Not saved yet. Was \(Fmt.money(r.balanceCents))")
                } else if r.balanceCents == nil {
                    Badge("Missing", warn: true)
                } else if r.adjusted {
                    Badge("Adjusted", warn: true).help("Original value \(Fmt.money(r.originalCents))")
                } else if let s = r.source {
                    Badge(sourceLabel(s))
                }
            }
            .width(96)
            TableColumn("") { r in
                if r.balanceCents != nil {
                    Button { historyFor = historyFor == r.id ? nil : r.id } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.borderless)
                    .help("History: where this number came from")
                    .accessibilityLabel("History for \(r.account.spokenName(among: accounts))")
                    .popover(isPresented: Binding(get: { historyFor == r.id }, set: { if !$0 { historyFor = nil } }),
                             arrowEdge: .trailing) {
                        HistoryView(name: r.account.displayName, entries: model.audit(model.ledgerMonth, r.id))
                    }
                }
            }
            .width(24)
        }
    }

    /// Revert and Save Changes, enabled only while the month has unsaved edits (the same bar as Settings).
    private func saveBar(_ plan: LedgerEditPlan) -> some View {
        let dirty = !drafts.isEmpty
        let problem = plan.problem
        return HStack(spacing: 12) {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad)
            } else if dirty {
                Label("You have unsaved changes", systemImage: "circle.fill")
                    .foregroundStyle(.secondary)
                    .labelStyle(DotLabelStyle(color: Theme.warn))
            } else if justSaved {
                Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good)
            }
            Spacer()
            Button("Revert") { model.ledgerDrafts[model.ledgerMonth] = nil }
                .disabled(!dirty)
            Button("Save Changes", action: save)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!dirty || problem != nil)
                .focusable()
                .focused($saveFocused)
                .saveButtonKeys(back: lastBox, save: save)
        }
        .font(.callout)
        .padding(.horizontal, 8)
    }

    /// Tab from the last box: to Save Changes, if there is something it can save.
    private func focusSave(from box: NSView) -> Bool {
        lastBox = box
        let plan = planLedgerEdits(rows: data?.rows ?? [], drafts: drafts)
        let canSave = !drafts.isEmpty && plan.problem == nil
        saveFocused = canSave
        return canSave
    }

    private func save() {
        // Leave the field being edited first, so it is tidied and its text is in the drafts.
        NSApp.keyWindow?.makeFirstResponder(nil)
        let month = model.ledgerMonth
        guard let data else { return }
        let plan = planLedgerEdits(rows: data.rows, drafts: model.ledgerDrafts[month] ?? [:])
        guard plan.invalid.isEmpty else { return }
        if model.change({ try $0.saveLedgerEdits(month, plan.changes) }) {
            model.ledgerDrafts[month] = nil
            justSaved = true
        }
    }
}

/// Confirms a save made on Enter balances, on screen and to VoiceOver.
private struct SaveNotice: View {
    let text: String

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good) }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.good.opacity(0.12)))
            .task {
                // Said once the page change itself has been announced, which would otherwise cut it off.
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                var say = AttributedString(text)
                say.accessibilitySpeechAnnouncementPriority = .high
                AccessibilityNotification.Announcement(say).post()
            }
    }
}

/// Audit trail of one balance (REQ-13).
struct HistoryView: View {
    let name: String
    let entries: [AuditEntry]

    private static let utc: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private func when(_ at: String) -> String {
        Self.utc.date(from: at)?.formatted(date: .abbreviated, time: .shortened) ?? at
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("History · \(name)").font(.headline)
            if entries.isEmpty { Text("No history recorded.").foregroundStyle(.secondary) }
            ForEach(Array(entries.enumerated()), id: \.offset) { _, a in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Text("\(a.action) · \(a.source.map(sourceLabel) ?? "—") · ").bold())\(Text(when(a.at)).foregroundStyle(.secondary))")
                    Text((a.oldCents.map { Fmt.money($0) + " → " } ?? "") + (a.newCents.map { Fmt.money($0) } ?? "removed"))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .font(.callout)
        .padding(14)
        .frame(minWidth: 280, alignment: .leading)
    }
}

/// The Bulk Load menu, on the Ledger and on the dashboard before there's a chart.
struct BulkLoadMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu("Bulk Load", systemImage: "square.and.arrow.down.on.square") {
            Button("Export Empty CSV Template…") { model.exportBulkTemplate() }
            Button("Load Filled-in CSV…") { model.chooseBulkImportFile() }
        }
        .fixedSize()
        .help("Fill in many past months at once from a spreadsheet")
    }
}

/// Asks before loading a checked CSV. Every page with a Bulk Load menu needs it.
struct BulkImportConfirmation: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Load balances from “\(model.pendingBulkImport?.file ?? "")”?",
                isPresented: Binding(get: { model.pendingBulkImport != nil }, set: { if !$0 { model.pendingBulkImport = nil } }),
                presenting: model.pendingBulkImport
            ) { _ in
                Button("Load Balances") { model.commitBulkImport() }
            } message: { p in
                let q = p.plan
                Text("\(q.months.count) months: \(q.added) new, \(q.changed) replacing a different amount, \(q.unchanged) already the same. Replaced amounts are kept in each balance's history.")
            }
    }
}
