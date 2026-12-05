import LedgerCore
import SwiftUI

/// Enter every active account's balance for a month, then save them together.
/// Each month starts from a clean slate: $0.00 in red until typed or filled, even if it was saved before.
struct EnterView: View {
    @Environment(AppModel.self) private var model
    @State private var month = Fmt.currentMonth()
    @State private var data: MonthData?
    @State private var vals: [String: String] = [:]
    @State private var entered: Set<String> = []
    @State private var errors: [String: String] = [:]

    private var rows: [MonthRow] { data?.rows.filter { $0.account.active } ?? [] }
    private var unset: [MonthRow] { rows.filter { !entered.contains($0.id) } }
    private var total: Int64 { rows.reduce(0) { $0 + (Fmt.parseCents(vals[$1.id] ?? "") ?? 0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                Card { table }
                footer
            }
            .padding(20)
        }
        .navigationTitle("Enter balances")
        .task(id: month) { load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { month = Fmt.addMonths(month, -1) } label: { Image(systemName: "chevron.left") }
                .help("Previous month")
            Text(Fmt.monthLabel(month)).font(.title2.weight(.semibold)).frame(minWidth: 110)
            Button { month = Fmt.addMonths(month, 1) } label: { Image(systemName: "chevron.right") }
                .help("Next month")
            Button("This month") { month = Fmt.currentMonth() }.disabled(month == Fmt.currentMonth())
            Text(data?.exists == true ? "Saved before · saving again replaces it" : "Not saved yet")
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Fill the rest from last month", action: fillFromLast)
                .disabled(!unset.contains { $0.priorCents != nil })
        }
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
            GridRow {
                Text("Account"); Text("Owner")
                Text("Last month").gridColumnAlignment(.trailing)
                Text("Balance").gridColumnAlignment(.trailing)
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Divider()
            ForEach(rows) { r in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.account.displayName)
                        Text(r.account.institution).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(r.account.owner).fontWeight(.semibold).foregroundStyle(Theme.owner(r.account.owner))
                    Text(Fmt.money(r.priorCents)).foregroundStyle(.secondary).monospacedDigit()
                    VStack(alignment: .trailing, spacing: 2) {
                        MoneyField(text: binding(r.id), unset: !entered.contains(r.id), invalid: errors[r.id] != nil,
                                   label: "Balance for \(r.account.displayName)")
                        if let e = errors[r.id] { Text(e).font(.caption).foregroundStyle(Theme.bad) }
                    }
                }
            }
            Divider()
            GridRow {
                Text("Total").bold(); Color.clear.frame(height: 1); Color.clear.frame(height: 1)
                Text(Fmt.money(total)).bold().monospacedDigit()
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Save \(Fmt.monthLabel(month))", action: save)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!unset.isEmpty || rows.isEmpty)
            if !unset.isEmpty {
                Text("\(unset.count) account\(unset.count > 1 ? "s" : "") still need\(unset.count > 1 ? "" : "s") a balance. Type 0 for an empty account.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func binding(_ id: String) -> Binding<String> {
        Binding(get: { vals[id] ?? "" }, set: { vals[id] = $0; entered.insert(id); errors[id] = nil })
    }

    private func load() {
        data = model.month(month)
        vals = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Fmt.money(0)) })
        entered = []
        errors = [:]
    }

    private func fillFromLast() {
        for r in unset { if let p = r.priorCents { vals[r.id] = Fmt.money(p); entered.insert(r.id) } }
    }

    private func save() {
        var entries: [BalanceEntry] = [], errs: [String: String] = [:]
        for r in rows where entered.contains(r.id) {
            if let c = Fmt.parseCents(vals[r.id] ?? "") { entries.append(BalanceEntry(accountId: r.id, cents: c)) }
            else { errs[r.id] = "Enter a number like 12,345.67 (no negatives)." }
        }
        errors = errs
        guard errs.isEmpty, !entries.isEmpty else { return }
        let m = month
        if model.change({ try $0.saveMonth(m, manual: entries) }) { model.showInLedger(m) }
    }
}

/// A right-aligned money text field that tidies itself into "$1,234.56" when you leave it.
/// Red while it still holds the placeholder $0.00 nobody has confirmed.
struct MoneyField: View {
    @Binding var text: String
    var unset = false
    var invalid = false
    var label: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .textFieldStyle(.roundedBorder)
            .frame(width: 150)
            .foregroundStyle(unset || invalid ? Theme.bad : .primary)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(unset || invalid ? Theme.bad : .clear))
            .focused($focused)
            .onChange(of: focused) { if !focused { let t = Fmt.tidyMoneyInput(text); if t != text { text = t } } }
            .onSubmit { let t = Fmt.tidyMoneyInput(text); if t != text { text = t } }
            .accessibilityLabel(label)
    }
}
