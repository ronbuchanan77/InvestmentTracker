import InvestmentTrackerCore
import SwiftUI

let TAX_BUCKETS = ["Registered", "Spousal RRSP", "TFSA", "Non-Registered"]

/// Account IDs never change. Aliases, owners, tax buckets, order and the active flag can.
struct AccountsView: View {
    @Environment(AppModel.self) private var model
    @State private var registering = false
    @State private var query = ""
    @FocusState private var searching: Bool

    /// Accounts matching the search box (name, alias, institution, type, owner, bucket or last four digits).
    private var shown: [Account] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.accounts }
        return model.accounts.filter { a in
            [a.name, a.alias ?? "", a.institution, a.accountType, a.owner, a.taxBucket, a.last4 ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Account IDs never change. Aliases, owners, tax buckets, order and the active flag can. Only the last four digits of an account number are shown.")
                .font(.callout).foregroundStyle(.secondary)
            Table(of: Account.self) {
                TableColumn("") { _ in
                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        .help("Drag to reorder")
                }
                .width(16)
                TableColumn("Institution") { a in
                    InstitutionPill(a.institution).opacity(a.active ? 1 : 0.55)
                }
                .width(min: 80, ideal: 100)
                TableColumn("Account") { a in
                    HStack(spacing: 4) {
                        Text(a.name)
                        if let l4 = a.last4, !a.name.contains(l4) { Text("····\(l4)").foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                    .opacity(a.active ? 1 : 0.55)
                }
                .width(min: 140, ideal: 200)
                TableColumn("Type") { a in
                    Text(a.accountType).foregroundStyle(.secondary).opacity(a.active ? 1 : 0.55)
                }
                .width(min: 50, ideal: 70)
                TableColumn("Alias") { a in
                    CommitField(value: a.alias ?? "", placeholder: "None", label: "Alias for \(a.name)") { v in
                        model.change { try $0.updateAccount(a.id, AccountPatch(alias: v)) }
                    }
                }
                .width(min: 90, ideal: 170)
                TableColumn("Owner") { a in
                    Picker("Owner of \(a.name)", selection: Binding(get: { a.owner }, set: { o in
                        model.change { try $0.updateAccount(a.id, AccountPatch(owner: o)) }
                    })) { ForEach(OWNERS, id: \.self) { Text($0).tag($0) } }
                    .labelsHidden()
                }
                .width(86)
                TableColumn("Tax bucket") { a in
                    CommitField(value: a.taxBucket, placeholder: "Tax bucket", label: "Tax bucket for \(a.name)", suggestions: TAX_BUCKETS) { v in
                        let t = v.trimmingCharacters(in: .whitespaces)
                        if t.isEmpty { return false } // the web app ignores an emptied bucket too
                        return model.change { try $0.updateAccount(a.id, AccountPatch(taxBucket: t)) }
                    }
                }
                .width(min: 110, ideal: 130)
                TableColumn("Active") { a in
                    Toggle("\(a.name) active", isOn: Binding(get: { a.active }, set: { on in
                        model.change { try $0.updateAccount(a.id, AccountPatch(active: on)) }
                    }))
                    .labelsHidden()
                }
                .width(50)
            } rows: {
                ForEach(shown) { a in TableRow(a).draggable(a.id) }
                    .dropDestination(for: String.self) { index, ids in drop(ids, at: index) }
            }
            .fitTableToRows()
            Spacer(minLength: 0)
        }
        .padding(16)
        .navigationTitle("Accounts")
        .searchable(text: $query, placement: .toolbar, prompt: "Find account")
        .searchFocused($searching)
        .onAppear { if model.findAccount > 0 { searching = true } }
        .onChange(of: model.findAccount) { searching = true }
        .toolbar {
            Button { registering = true } label: { Label("Register Account", systemImage: "plus") }
                .help("Register an account")
        }
        .sheet(isPresented: $registering) { RegisterAccountSheet() }
    }

    /// A dragged account lands just above the row it was dropped on (or last, below every row).
    /// LedgerService.moveAccount keeps active accounts above inactive ones.
    private func drop(_ ids: [String], at index: Int) {
        let rows = shown
        let known = Set(model.accounts.map(\.id))
        let target = rows.indices.contains(index) ? rows[index].id : nil
        for id in ids where known.contains(id) {
            // In a filtered list, "after the last row" means just after that row, not the end of everything.
            let before = target ?? rows.last.flatMap { last in
                model.accounts.firstIndex { $0.id == last.id }.flatMap { i in
                    model.accounts.indices.contains(i + 1) ? model.accounts[i + 1].id : nil
                }
            }
            model.change { try $0.moveAccount(id, before: before) }
        }
    }
}

/// A text field that saves when you press Return or leave it, and reverts if the save is refused.
struct CommitField: View {
    let value: String
    let placeholder: String
    let label: String
    var suggestions: [String] = []
    /// Returns true if the new value was saved.
    let commit: (String) -> Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text, prompt: Text(placeholder))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .textInputSuggestions {
                ForEach(suggestions.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }, id: \.self) {
                    Text($0).textInputCompletion($0)
                }
            }
            .onAppear { text = value }
            .onChange(of: value) { if !focused { text = value } }
            .onSubmit(save)
            .onChange(of: focused) { if !focused { save() } }
            .accessibilityLabel(label)
    }

    private func save() {
        guard text != value else { return }
        if !commit(text) { text = value }
    }
}

struct RegisterAccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var institution = "Aligned"
    @State private var name = ""
    @State private var number = ""
    @State private var owner = "Ron"
    @State private var type = "TFSA"
    @State private var bucket = "TFSA"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Register an account").font(.headline)
            Form {
                TextField("Institution", text: $institution)
                TextField("Name", text: $name, prompt: Text("Ron TFSA"))
                TextField("Account number", text: $number, prompt: Text("Optional"))
                Picker("Owner", selection: $owner) { ForEach(OWNERS, id: \.self) { Text($0).tag($0) } }
                TextField("Type", text: $type)
                Picker("Tax bucket", selection: $bucket) { ForEach(TAX_BUCKETS, id: \.self) { Text($0).tag($0) } }
            }
            Text("With an account number, the account's ID is the institution plus the number, and only its last four digits are shown.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Register Account", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || institution.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func save() {
        let a = NewAccount(institution: institution, name: name, accountNumber: number, owner: owner, accountType: type, taxBucket: bucket)
        if model.change({ try $0.createAccount(a) }) { dismiss() }
    }
}
