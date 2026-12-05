import InvestmentTrackerCore
import SwiftUI

/// Committed balances for one month, with where each number came from.
struct LedgerView: View {
    @Environment(AppModel.self) private var model
    @State private var data: MonthData?
    @State private var historyFor: String?
    @State private var adjusting: MonthRow?
    @State private var deleting: MonthRow?

    var body: some View {
        detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Ledger")
        .task(id: "\(model.ledgerMonth)|\(model.revision)") { data = model.month(model.ledgerMonth) }
        .sheet(item: $adjusting) { r in AdjustSheet(month: model.ledgerMonth, row: r) }
        .confirmationDialog(
            deleting.map { "Delete the \(Fmt.monthLabel(model.ledgerMonth)) balance for \($0.account.displayName)?" } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { r in
            Button("Delete Balance", role: .destructive) {
                let m = model.ledgerMonth
                model.change { try $0.deleteBalance(m, r.id) }
            }
        } message: { r in
            Text("\(Fmt.money(r.balanceCents)) will be removed from \(Fmt.monthLabel(model.ledgerMonth)). The account itself stays, and the deletion is kept in its history.")
        }
    }

    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.monthLabel(model.ledgerMonth)).font(.title2.weight(.semibold))
                Text("Snapshot date \(data?.snapshotDate ?? "—")").foregroundStyle(.secondary)
                Spacer()
                monthSelector
                Button("Enter balances") { model.section = .enter }.padding(.leading, 8)
            }
            Text("Click an amount to adjust it. Click the clock to see where a number came from.")
                .font(.callout).foregroundStyle(.secondary)

            if let data, data.exists {
                table(data)
                let recorded = data.rows.filter { $0.balanceCents != nil }
                HStack {
                    Text("Total (\(recorded.count) accounts)").bold()
                    Spacer()
                    Text(Fmt.money(recorded.reduce(Int64(0)) { $0 + ($1.balanceCents ?? 0) })).bold().monospacedDigit()
                }
                .padding(.horizontal, 8)
            } else if data != nil {
                ContentUnavailableView("Nothing recorded for \(Fmt.monthLabel(model.ledgerMonth)) yet", systemImage: "tray")
            }
        }
        .padding(16)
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

    private func table(_ data: MonthData) -> some View {
        Table(data.rows) {
            TableColumn("Account") { r in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(r.account.displayName)
                        if let l4 = r.account.last4, !r.account.displayName.contains(l4) { Text("····\(l4)").foregroundStyle(.secondary) }
                    }
                    Text(r.account.institution + (r.account.active ? "" : " · inactive")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .width(min: 150, ideal: 180)
            TableColumn("Owner") { r in
                Text(r.account.owner).fontWeight(.semibold).foregroundStyle(Theme.owner(r.account.owner))
            }
            .width(50)
            TableColumn("Tax bucket") { r in Text(r.account.taxBucket) }
                .width(min: 90, ideal: 100)
            TableColumn("Balance") { r in
                HStack {
                    Spacer()
                    if let c = r.balanceCents {
                        Button(Fmt.money(c)) { adjusting = r }
                            .buttonStyle(.plain).monospacedDigit()
                            .help("Click to adjust")
                    } else { Badge("Missing", warn: true) }
                }
            }
            .width(115)
            TableColumn("Status") { r in
                if r.adjusted {
                    Badge("Adjusted", warn: true).help("Original value \(Fmt.money(r.originalCents))")
                } else if let s = r.source {
                    Badge(sourceLabel(s))
                }
            }
            .width(80)
            TableColumn("") { r in
                if r.balanceCents != nil {
                    HStack(spacing: 6) {
                        Button { historyFor = historyFor == r.id ? nil : r.id } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .buttonStyle(.borderless)
                        .help("History: where this number came from")
                        .accessibilityLabel("History")
                        .popover(isPresented: Binding(get: { historyFor == r.id }, set: { if !$0 { historyFor = nil } }),
                                 arrowEdge: .trailing) {
                            HistoryView(name: r.account.displayName, entries: model.audit(model.ledgerMonth, r.id))
                        }
                        Menu {
                            Button("Adjust Balance…") { adjusting = r }
                            Button("Delete Balance…", role: .destructive) { deleting = r }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Adjust or delete this balance")
                        .accessibilityLabel("Actions")
                    }
                } else {
                    Button("Enter") { model.section = .enter }.buttonStyle(.link).font(.caption)
                }
            }
            .width(52)
        }
    }
}

/// Changes a committed balance (REQ-19). The first value ever saved is kept as the original.
struct AdjustSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let month: String
    let row: MonthRow
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Adjust \(row.account.displayName)").font(.headline)
            Text(Fmt.monthLabel(month)).foregroundStyle(.secondary)
            LabeledContent("Current balance", value: Fmt.money(row.balanceCents)).monospacedDigit()
            if row.adjusted { LabeledContent("Original value", value: Fmt.money(row.originalCents)).monospacedDigit() }
            LabeledContent("New balance") {
                MoneyField(text: $text, label: "New balance", invalid: error != nil)
            }
            if let error { Text(error).font(.caption).foregroundStyle(Theme.bad) }
            Text("The original value is kept in the history.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Change Balance", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { text = Fmt.money(row.balanceCents) }
    }

    private func save() {
        guard let cents = Fmt.parseCents(text) else { error = "Enter a non-negative amount such as 12,345.67."; return }
        if cents == row.balanceCents { dismiss(); return }
        let (m, id) = (month, row.id)
        if model.change({ try $0.adjustBalance(m, id, cents) }) { dismiss() }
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
