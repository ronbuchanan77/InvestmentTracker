import InvestmentTrackerCore
import SwiftUI

/// The Accounts page's tabs: what is owned, where it's held, and by whom.
enum AccountsTab: String, CaseIterable, Identifiable {
    case accounts = "Accounts", institutions = "Institutions", owners = "Owners"
    var id: String { rawValue }
}

/// Accounts, institutions and owners: everything about the user's own situation lives here.
struct AccountsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("accountsTab") private var tab: AccountsTab = .accounts
    @State private var query = ""
    @State private var editing: AccountEditorSheet.Target?
    @State private var editingInstitution: InstitutionEditorSheet.Target?
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Accounts").font(.system(size: 24, weight: .semibold)).tracking(-0.4)
            HStack(spacing: 12) {
                SegmentedTabs(options: AccountsTab.allCases.map { ($0, $0.rawValue) }, selection: $tab)
                    .demoTarget("accounts:tab")
                Spacer()
                if tab == .accounts {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                        TextField("Find account", text: $query).textFieldStyle(.plain).focused($searching)
                            .accessibilityLabel("Find account")
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 10).frame(width: 220, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Theme.surface))
                    .inputOutline(radius: 9)
                    Button { editing = .new } label: { Label("Add Account", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).help("Add an account")
                } else if tab == .institutions {
                    Button { editingInstitution = .new } label: { Label("Add Institution", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).help("Add a bank, brokerage or other institution")
                }
            }
            switch tab {
            case .accounts: AccountsTable(query: query, editing: $editing)
            case .institutions: InstitutionsEditor(editing: $editingInstitution)
            case .owners: OwnersEditor()
            }
        }
        .padding(Theme.pagePadding)
        .frame(maxWidth: 1240, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
        .navigationTitle("Accounts")
        .onChange(of: query) { if !query.isEmpty { tab = .accounts } }
        .onAppear { if model.findAccount > 0 { tab = .accounts; searching = true } }
        .onChange(of: model.findAccount) { tab = .accounts; searching = true }
        .onChange(of: DemoTour.shared.sheet) {
            switch DemoTour.shared.sheet {
            case "account": editing = .new
            case "institution": editingInstitution = .new
            default: break
            }
        }
        .sheet(item: $editing) { AccountEditorSheet(target: $0) }
        .sheet(item: $editingInstitution) { InstitutionEditorSheet(target: $0) }
    }
}

// ---------- accounts ----------

/// The accounts table. Owners, tax buckets, aliases, order and the active flag change in place; everything else in
/// the Edit sheet. Only an account with no balances can be deleted (history would change); an old one is made
/// inactive instead.
struct AccountsTable: View {
    @Environment(AppModel.self) private var model
    let query: String
    @Binding var editing: AccountEditorSheet.Target?
    @State private var layout = TableLayout()

    /// Accounts matching the search box (name, alias, institution, owner, bucket or last four digits).
    private var shown: [Account] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.accounts }
        return model.accounts.filter { a in
            [a.name, a.alias ?? "", a.institution, a.owner, a.taxBucket, a.last4 ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    var body: some View {
        if model.accounts.isEmpty {
            EmptyAccounts(editing: $editing)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Aliases, owners, tax buckets, order and the active flag change right here; use Edit for the rest, or to delete an account with no balances. Accounts with history can't be deleted: turn off Active instead.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                table
                    .onGeometryChange(for: TableLayout.self) { .accounts(width: $0.size.width) } action: { layout = $0 }
                    .padding(12).cardBackground()
                Spacer(minLength: 0)
            }
        }
    }

    private func spoken(_ a: Account) -> String { a.spokenName(among: model.accounts) }

    private var table: some View {
        // Held here: an accessibility action runs outside the view, where the environment can't be read.
        let model = self.model, shown = self.shown
        func canMove(_ id: String, up: Bool) -> Bool { accountMove(id, up: up, shown: shown, all: model.accounts) != nil }
        func move(_ id: String, up: Bool) {
            guard let move = accountMove(id, up: up, shown: shown, all: model.accounts) else { return }
            model.change { try $0.moveAccount(id, before: move.before) }
        }
        func moveButton(_ title: String, _ id: String, up: Bool) -> some View {
            Button(title) { move(id, up: up) }.disabled(!canMove(id, up: up))
        }
        // VoiceOver is only offered the moves that can be made.
        @ViewBuilder func moveActions(_ id: String) -> some View {
            if canMove(id, up: true) { Button("Move Up") { move(id, up: true) } }
            if canMove(id, up: false) { Button("Move Down") { move(id, up: false) } }
        }
        return Table(of: Account.self) {
            // A plain image, so that a mouse-down starts the row's drag. Keyboard focus reaches it, the mouse doesn't.
            TableColumn("") { a in
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                    .help("Drag to reorder, or right-click for Move Up and Move Down")
                    .focusable(interactions: .activate)
                    .onKeyPress(.upArrow) { move(a.id, up: true); return .handled }
                    .onKeyPress(.downArrow) { move(a.id, up: false); return .handled }
                    .accessibilityLabel("Reorder \(spoken(a))")
                    .accessibilityActions { moveActions(a.id) }
            }
            .width(24)
            if !layout.foldsOwnerAndInstitution {
                TableColumn("Institution") { a in
                    InstitutionPill(a.institution).opacity(a.active ? 1 : 0.55)
                }
                .width(min: 80, ideal: 100)
            }
            TableColumn("Account") { a in
                if layout.foldsOwnerAndInstitution {
                    VStack(alignment: .leading, spacing: 3) {
                        accountName(a).accessibilityActions { moveActions(a.id) }
                        HStack(spacing: 4) {
                            InstitutionPill(a.institution).opacity(a.active ? 1 : 0.55)
                            ownerPicker(a).controlSize(.small).fixedSize()
                        }
                    }
                    .padding(.vertical, 2)
                } else {
                    accountName(a).accessibilityActions { moveActions(a.id) }
                }
            }
            .width(min: 140, ideal: layout.foldsOwnerAndInstitution ? 190 : 200)
            TableColumn("Alias") { a in
                CommitField(value: a.alias ?? "", placeholder: "None", label: "Alias for \(spoken(a))") { v in
                    model.change { try $0.updateAccount(a.id, AccountPatch(alias: v)) }
                }
                .environment(model) // a moved row's cell is rebuilt without the page's environment
            }
            .width(min: 90, ideal: layout.foldsOwnerAndInstitution ? 120 : 150)
            if !layout.foldsOwnerAndInstitution {
                TableColumn("Owner") { a in ownerPicker(a) }
                    .width(min: 86, ideal: 96)
            }
            TableColumn("Tax bucket") { a in
                CommitField(value: a.taxBucket, placeholder: "Tax bucket", label: "Tax bucket for \(spoken(a))",
                            suggestions: model.taxBucketSuggestions) { v in
                    let t = v.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty { return false } // an emptied bucket is ignored
                    return model.change { try $0.updateAccount(a.id, AccountPatch(taxBucket: t)) }
                }
                .environment(model)
            }
            .width(min: 110, ideal: layout.foldsOwnerAndInstitution ? 120 : 130)
            TableColumn("Active") { a in
                Toggle("\(spoken(a)) active", isOn: Binding(get: { a.active }, set: { on in
                    model.change { try $0.updateAccount(a.id, AccountPatch(active: on)) }
                }))
                .labelsHidden()
            }
            .width(44)
            TableColumn("") { a in
                Button("Edit") { editing = .edit(a.id) }
                    .accessibilityLabel("Edit \(spoken(a))")
                    .help("Change \(a.displayName)'s name, institution, type or how it's found on the portal page")
            }
            .width(44)
        } rows: {
            ForEach(shown) { a in
                TableRow(a).draggable(a.id).contextMenu {
                    moveButton("Move Up", a.id, up: true)
                    moveButton("Move Down", a.id, up: false)
                }
            }
                .dropDestination(for: String.self) { index, ids in drop(ids, at: index) }
        }
        .fitTableToRows()
        .id(layout) // a table of its own for each set of columns, so none keeps another's widths
    }

    private func accountName(_ a: Account) -> some View {
        HStack(spacing: 4) {
            Text(a.name)
            if let l4 = a.last4, !a.name.contains(l4) { Text("····\(l4)").foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .opacity(a.active ? 1 : 0.55)
        .help(a.matchText.map { "Found on the portal page by \"\(maskedMatchText($0) ?? "")\"" } ?? "")
    }

    private func ownerPicker(_ a: Account) -> some View {
        Picker("Owner of \(spoken(a))", selection: Binding(get: { a.ownerId }, set: { o in
            model.change { try $0.updateAccount(a.id, AccountPatch(ownerId: o)) }
        })) { ForEach(model.owners) { Text($0.name).tag($0.id) } }
        .labelsHidden()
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

/// No accounts yet: say what's needed first.
private struct EmptyAccounts: View {
    @Environment(AppModel.self) private var model
    @Binding var editing: AccountEditorSheet.Target?
    @AppStorage("accountsTab") private var tab: AccountsTab = .accounts

    var body: some View {
        ContentUnavailableView {
            Label("No accounts yet", systemImage: "building.columns")
        } description: {
            if model.owners.isEmpty {
                Text("Add the people who own accounts first, on the Owners tab.")
            } else if model.institutions.isEmpty {
                Text("Add the banks, brokerages or other places your accounts are held first, on the Institutions tab.")
            } else {
                Text("Add each account you want to track. Its balance is entered once a month.")
            }
        } actions: {
            if model.owners.isEmpty {
                Button("Add Owners") { tab = .owners }.buttonStyle(.borderedProminent)
            } else if model.institutions.isEmpty {
                Button("Add Institutions") { tab = .institutions }.buttonStyle(.borderedProminent)
            } else {
                Button("Add Account") { editing = .new }.buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Stands in for the Dashboard and Enter balances while there are no accounts.
struct NoAccountsYet: View {
    @Environment(AppModel.self) private var model
    @State private var editing: AccountEditorSheet.Target?

    var body: some View {
        ContentUnavailableView {
            Label("Add your accounts first", systemImage: "building.columns")
        } actions: {
            Button("Add Account") { editing = .new }.buttonStyle(.borderedProminent)
            // The editor needs an owner and an institution, which the setup assistant adds.
            if model.owners.isEmpty || model.institutions.isEmpty {
                Button("Set Up Investment Tracker…") { model.showingSetup = true }.buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $editing) { AccountEditorSheet(target: $0) }
    }
}

extension AppModel {
    /// Tax buckets to suggest: the Canadian defaults plus any already in use.
    var taxBucketSuggestions: [String] {
        var seen = Set<String>()
        return (SUGGESTED_TAX_BUCKETS + accounts.map(\.taxBucket)).filter { seen.insert($0.lowercased()).inserted }
    }

    /// Runs a change and reloads. Returns the error's text instead of showing the app's alert, for a sheet that
    /// shows it next to the field.
    func tryChange(_ body: (LedgerService) throws -> Void) -> String? {
        guard let ledger else { return "The ledger isn't open." }
        do { try body(ledger); try reload(); return nil }
        catch { try? reload(); return error.localizedDescription }
    }
}

extension Notification.Name {
    /// Posted by the app's model before the window closes or the app quits, so boxes still being typed in save.
    static let commitFields = Notification.Name("commitFields")
}

/// The suggestions to offer for what has been typed: all of them until the text differs from what was there.
/// Narrowing the list for a box nobody is typing in crashes macOS (NSTableViewException) once the Accounts table
/// is scrolled, so only typing narrows it.
func matchingSuggestions(_ all: [String], typed: String, saved: String) -> [String] {
    typed.isEmpty || typed == saved ? all : all.filter { $0.localizedCaseInsensitiveContains(typed) }
}

/// A text field that saves when you press Return or leave it (the box, its page or the app), and reverts if the save
/// is refused.
struct CommitField: View {
    let value: String
    let placeholder: String
    let label: String
    var suggestions: [String] = []
    /// Returns true if the new value was saved.
    let commit: (String) -> Bool
    @Environment(AppModel.self) private var model
    @State private var text = ""
    /// What the box held before the user's typing: without any, there is nothing to save.
    @State private var shown = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text, prompt: Text(placeholder))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .inputOutline()
            .focused($focused)
            .textInputSuggestions {
                ForEach(matchingSuggestions(suggestions, typed: text, saved: shown), id: \.self) {
                    Text($0).textInputCompletion($0)
                }
            }
            .onAppear { text = value; shown = value }
            .onChange(of: value) { if !focused || text == shown { text = value; shown = value } }
            .onSubmit(save)
            .onChange(of: focused) { if !focused { save() } }
            .onDisappear(perform: save)
            .onReceive(NotificationCenter.default.publisher(for: .commitFields, object: model)) { _ in save() }
            .accessibilityLabel(label)
    }

    private func save() {
        guard text != shown, text != value else { return }
        if commit(text) {
            shown = text
            model.fieldSavedAt = Date()
        } else {
            text = value; shown = value
        }
    }
}

/// Adds an account, or edits every field of one.
struct AccountEditorSheet: View {
    enum Target: Identifiable, Hashable {
        case new, edit(String)
        var id: String { switch self { case .new: "new"; case .edit(let id): id } }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: Target
    @State private var institutionId: Int64 = 0
    @State private var ownerId: Int64 = 0
    @State private var name = ""
    @State private var alias = ""
    @State private var bucket = ""
    @State private var match = ""
    @State private var error: String?
    @State private var loaded = false
    @State private var confirmingDelete = false

    private var account: Account? {
        if case .edit(let id) = target { return model.accounts.first { $0.id == id } }
        return nil
    }
    private var institution: Institution? { model.institutions.first { $0.id == institutionId } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(account == nil ? "Add an account" : "Edit \(account!.displayName)").font(.headline)
            if model.owners.isEmpty || model.institutions.isEmpty {
                Text(model.owners.isEmpty ? "Add an owner first, on the Owners tab." : "Add an institution first, on the Institutions tab.")
                    .foregroundStyle(.secondary)
            } else {
                Form {
                    Picker("Institution", selection: $institutionId) {
                        ForEach(model.institutions) { Text($0.name).tag($0.id) }
                    }
                        .demoTarget("sheet:acct:institution")
                    Picker("Owner", selection: $ownerId) {
                        ForEach(model.owners) { Text($0.name).tag($0.id) }
                    }
                        .demoTarget("sheet:acct:owner")
                    TextField("Name", text: $name, prompt: Text("e.g. TFSA, Group RRSP, Chequing"))
                        .demoTarget("sheet:acct:name")
                    if account != nil {
                        TextField("Alias", text: $alias, prompt: Text("Optional: shown instead of the name"))
                    }
                    TextField("Tax bucket", text: $bucket, prompt: Text("e.g. Registered, TFSA, Non-Registered"))
                        .demoTarget("sheet:acct:bucket")
                        .textInputSuggestions {
                            ForEach(matchingSuggestions(model.taxBucketSuggestions, typed: bucket, saved: account?.taxBucket ?? ""),
                                    id: \.self) {
                                Text($0).textInputCompletion($0)
                            }
                        }
                    TextField("Find on portal page", text: $match, prompt: Text(matchPrompt))
                        .demoTarget("sheet:acct:match")
                }
                Text(matchHelp).font(.caption).foregroundStyle(Theme.footnote).fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if let a = account, model.hasNoBalances(a.id) {
                    Button("Delete…", role: .destructive) { confirmingDelete = true }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(account == nil ? "Add Account" : "Save", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .demoTarget("sheet:acct:add")
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || institution == nil
                              || !model.owners.contains { $0.id == ownerId })
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear(perform: load)
        .confirmationDialog("Delete \(account?.displayName ?? "")?", isPresented: $confirmingDelete) {
            Button("Delete Account", role: .destructive) {
                guard let a = account else { return }
                if let err = model.deleteAccount(a.id) { error = err } else { dismiss() }
            }
        } message: {
            Text("It has no balances recorded. You can't undo this.")
        }
        .onChange(of: [name, match, bucket]) { error = nil }
        .onChange(of: DemoTour.shared.fill) {
            let f = DemoTour.shared.fill
            if let v = f["institution"], let i = model.institutions.first(where: { $0.name == v }) { institutionId = i.id }
            if let v = f["owner"], let o = model.owners.first(where: { $0.name == v }) { ownerId = o.id }
            if let v = f["name"] { name = v }
            if let v = f["bucket"] { bucket = v }
            if let v = f["match"] { match = v }
        }
        .onChange(of: DemoTour.shared.submit) { save() }
    }

    private var matchPrompt: String {
        switch PortalReader.forURL(institution?.portalURL) {
        case .sunlife: "Plan code, e.g. DCPP"
        case .aligned: "Account number, or its last 4 digits"
        case .generic: institution?.portalURL == nil ? "Optional" : "e.g. the account number, or its last 4 digits"
        }
    }

    private var matchHelp: String {
        guard let inst = institution else { return "" }
        guard inst.portalURL != nil else {
            return "\(inst.name) has no portal address, so this account's balance is typed in each month. Find on portal page is only used for portals."
        }
        switch PortalReader.forURL(inst.portalURL) {
        case .sunlife: return "Sun Life's portal lists plans by code: DCPP, DPSP, RRSP or NREG. Enter the code for this plan so a capture fills it in."
        case .aligned: return "Aligned's portal lists accounts by number. Enter the number or its last four digits so a capture fills it in. Only the last four digits are shown in the app."
        case .generic: return "Text that appears next to this account's balance on \(inst.name)'s portal page, such as its account number (or last four digits) or its name there. A capture finds it and reads the balance beside it. Long numbers show only their last four digits in the app."
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let a = account {
            institutionId = a.institutionId; ownerId = a.ownerId; name = a.name; alias = a.alias ?? ""
            bucket = a.taxBucket; match = a.matchText ?? ""
        } else {
            institutionId = model.institutions.first?.id ?? 0
            ownerId = model.owners.first?.id ?? 0
        }
    }

    private func save() {
        let err: String?
        if let a = account {
            err = model.tryChange {
                try $0.updateAccount(a.id, AccountPatch(alias: alias, name: name, ownerId: ownerId, institutionId: institutionId,
                                                        taxBucket: bucket, matchText: match))
            }
        } else {
            err = model.tryChange {
                try $0.createAccount(NewAccount(institutionId: institutionId, ownerId: ownerId, name: name, matchText: match,
                                                taxBucket: bucket))
            }
        }
        if let err { error = err } else { dismiss() }
    }
}
