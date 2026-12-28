import InvestmentTrackerCore
import SwiftUI

// The Owners and Institutions tabs of the Accounts page, also shown by the setup assistant.
// Owners and institutions are the user's own: added, renamed and deleted here. A rename carries to every account
// and month; a delete is refused while any account still belongs to it.

// ---------- owners ----------

/// The owner being typed into the new-owner boxes. The setup assistant holds it too: Return and Continue depend on it.
@Observable @MainActor
final class OwnerDraft {
    var name = ""
    var fullName = ""
    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    var hasName: Bool { !trimmedName.isEmpty }
    /// Neither box has text.
    var isEmpty: Bool { !hasName && fullName.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Adds the typed owner and empties the boxes. False if there's no name, or it couldn't be added.
    @discardableResult
    func add(to model: AppModel) -> Bool {
        let n = trimmedName
        guard !n.isEmpty, model.change({ try $0.createOwner(name: n, fullName: fullName) }) else { return false }
        name = ""; fullName = ""
        return true
    }
}

struct OwnersEditor: View {
    @Environment(AppModel.self) private var model
    /// Inside a scroll view (the setup assistant): the table is exactly as tall as its rows instead of scrolling.
    var embedded = false
    @State var draft = OwnerDraft()
    @State private var deleting: Owner?
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The people who own the accounts, and a Joint owner if you have shared ones. Their names are used in the charts; the name on statements helps read portal pages that list several people's accounts, and is redacted from diagnostics files.")
                .font(.callout).foregroundStyle(.secondary).lineLimit(nil)
            if !model.owners.isEmpty {
                Table(model.owners) {
                    TableColumn("Name") { o in
                        HStack(spacing: 6) {
                            Circle().fill(Theme.owner(o.name)).frame(width: 9, height: 9)
                            CommitField(value: o.name, placeholder: "Name", label: "Name of \(o.name)") { v in
                                model.change { try $0.updateOwner(o.id, name: v) }
                            }
                        }
                    }
                    .width(min: 120, ideal: 160)
                    TableColumn("Name on statements") { o in
                        CommitField(value: o.fullName ?? "", placeholder: "Optional, e.g. JANE Q SMITH",
                                    label: "\(o.name)'s name on statements") { v in
                            model.change { try $0.updateOwner(o.id, fullName: v) }
                        }
                    }
                    .width(min: 160, ideal: 240)
                    TableColumn("Accounts") { o in
                        Text("\(o.accountCount)").monospacedDigit().foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(60)
                    TableColumn("") { o in
                        Button { deleting = o } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help(o.accountCount > 0 ? "\(o.name) owns accounts: give them another owner before deleting" : "Delete \(o.name)")
                            .accessibilityLabel("Delete \(o.name)")
                    }
                    .width(28)
                }
                .fitTableToRows(scrolls: !embedded)
            }
            HStack(spacing: 8) {
                TextField("New owner's name", text: $draft.name, prompt: Text("Name, e.g. Alex"))
                    .textFieldStyle(.roundedBorder).inputOutline().frame(width: 180)
                    .focused($nameFocused)
                    .onSubmit(add)
                TextField("Name on statements", text: $draft.fullName, prompt: Text("Name on statements (optional)"))
                    .textFieldStyle(.roundedBorder).inputOutline().frame(width: 240)
                    .onSubmit(add)
                Button("Add Owner", action: add)
                    .disabled(!draft.hasName)
            }
            Spacer(minLength: 0)
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { o in
            if o.accountCount > 0 {
                Button("OK", role: .cancel) {}
            } else {
                Button("Delete", role: .destructive) { model.change { try $0.deleteOwner(o.id) } }
            }
        } message: { o in
            Text(o.accountCount > 0 ? "\(o.name) still owns \(o.accountCount) account\(o.accountCount == 1 ? "" : "s"), so it can't be deleted yet. Give \(o.accountCount == 1 ? "it" : "them") another owner on the Accounts tab first." : "Any portal sign-ins that named \(o.name) are kept, without an owner.")
        }
    }

    private func add() {
        if draft.add(to: model) { nameFocused = true }
    }
}

// ---------- institutions ----------

struct InstitutionsEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var editing: InstitutionEditorSheet.Target?
    /// In the setup assistant: an Add button here (the Accounts page has one in the toolbar), and a table exactly
    /// as tall as its rows, since the assistant scrolls.
    var embedded = false
    @State private var deleting: Institution?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where the accounts are held. With a portal address, Enter balances can open the portal, fill in your login ID, and read the balances once you've signed in. Without one, balances are typed in.")
                .font(.callout).foregroundStyle(.secondary).lineLimit(nil)
            if model.institutions.isEmpty {
                Text("No institutions yet.").foregroundStyle(.secondary).padding(.vertical, 6)
            } else {
                Table(model.institutions) {
                    TableColumn("Institution") { i in InstitutionPill(i.name) }
                        .width(min: 90, ideal: 120)
                    TableColumn("Portal") { i in
                        if let u = i.portalURL {
                            Text(URL(string: u)?.host() ?? u).lineLimit(1).help(u)
                        } else {
                            Text("None: balances typed in").foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 130, ideal: 190)
                    TableColumn("Reads balances") { i in
                        if i.portalURL != nil {
                            let r = PortalReader.forURL(i.portalURL)
                            Text(r == .generic ? "By account text" : "\(r.label) reader")
                                .foregroundStyle(.secondary)
                                .help(r == .generic ? "Finds each account on the page by its \"Find on portal page\" text" : "A reader made for \(r.label)'s portal")
                        }
                    }
                    .width(min: 110, ideal: 130)
                    TableColumn("Sign-ins") { i in
                        Text(signInSummary(i)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .width(min: 80, ideal: 110)
                    TableColumn("Accounts") { i in
                        Text("\(i.accountCount)").monospacedDigit().foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .width(60)
                    TableColumn("") { i in
                        HStack(spacing: 6) {
                            Button("Edit") { editing = .edit(i.id) }
                            Button { deleting = i } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .help(i.accountCount > 0 ? "\(i.name) holds accounts: move them before deleting" : "Delete \(i.name)")
                                .accessibilityLabel("Delete \(i.name)")
                        }
                    }
                    .width(80)
                }
                .fitTableToRows(scrolls: !embedded)
            }
            if embedded {
                Button { editing = .new } label: { Label("Add Institution", systemImage: "plus") }
            }
            Spacer(minLength: 0)
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { i in
            if i.accountCount > 0 {
                Button("OK", role: .cancel) {}
            } else {
                Button("Delete", role: .destructive) { model.change { try $0.deleteInstitution(i.id) } }
            }
        } message: { i in
            Text(i.accountCount > 0 ? "\(i.name) still holds \(i.accountCount) account\(i.accountCount == 1 ? "" : "s"), so it can't be deleted yet. Move \(i.accountCount == 1 ? "it" : "them") to another institution with Edit on the Accounts tab first." : "Its portal sign-ins are deleted with it.")
        }
    }

    private func signInSummary(_ i: Institution) -> String {
        guard i.portalURL != nil else { return "" }
        if i.signIns.isEmpty { return "One, no login ID" }
        let owners = i.signIns.compactMap(\.ownerName)
        return owners.count == i.signIns.count ? owners.joined(separator: ", ") : "\(i.signIns.count)"
    }
}

/// Adds an institution, or edits its name, portal address and sign-ins. Everything is saved together on Save.
struct InstitutionEditorSheet: View {
    enum Target: Identifiable, Hashable {
        case new, edit(Int64)
        var id: String { switch self { case .new: "new"; case .edit(let id): "\(id)" } }
    }
    /// A sign-in as edited here. `savedId` is nil for one not saved yet; `id` is this row's own identity, so
    /// several unsaved rows stay apart.
    struct SignInDraft: Identifiable, Equatable {
        let id = UUID()
        var savedId: Int64?
        var loginId: String
        var ownerId: Int64?
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: Target
    @State private var name = ""
    @State private var url = ""
    @State private var signIns: [SignInDraft] = []
    @State private var error: String?
    @State private var loaded = false

    private var existing: Institution? {
        if case .edit(let id) = target { return model.institutions.first { $0.id == id } }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "Add an institution" : "Edit \(existing!.name)").font(.headline)
            Form {
                TextField("Name", text: $name, prompt: Text("e.g. Royal Bank, Wealthsimple, Company pension"))
                    .demoTarget("sheet:inst:name")
                TextField("Portal address", text: $url, prompt: Text("Optional: the sign-in page, e.g. www.mybank.com/login"))
                    .demoTarget("sheet:inst:url")
            }
            if !url.trimmingCharacters(in: .whitespaces).isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sign-ins").font(.subheadline.weight(.semibold))
                    Text("Add one per login you use at this portal. The login ID is typed into the sign-in page for you (never a password). Give a sign-in an owner when the login only shows that person's accounts.")
                        .font(.caption).foregroundStyle(Theme.footnote).fixedSize(horizontal: false, vertical: true)
                    ForEach($signIns) { $s in
                        HStack(spacing: 8) {
                            TextField("Login ID", text: $s.loginId, prompt: Text("Login ID (optional)"))
                                .textFieldStyle(.roundedBorder).inputOutline().frame(width: 200)
                                .demoTarget("sheet:inst:login")
                            Picker("Owner", selection: $s.ownerId) {
                                Text("Anyone's").tag(Int64?.none)
                                ForEach(model.owners) { Text($0.name).tag(Int64?.some($0.id)) }
                            }
                            .frame(width: 170)
                            .demoTarget("sheet:inst:owner")
                            Button { signIns.removeAll { $0.id == s.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help("Remove this sign-in")
                                .accessibilityLabel("Remove sign-in")
                        }
                    }
                    Button { signIns.append(SignInDraft(savedId: nil, loginId: "", ownerId: nil)) } label: {
                        Label("Add Sign-in", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .demoTarget("sheet:inst:addSignIn")
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Add Institution" : "Save", action: save)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .demoTarget("sheet:inst:add")
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear(perform: load)
        .onChange(of: url) { error = nil }
        .onChange(of: name) { error = nil }
        .onChange(of: DemoTour.shared.fill) {
            let f = DemoTour.shared.fill
            if let v = f["name"] { name = v }
            if let v = f["url"] { url = v }
            if f["login"] != nil || f["signinOwner"] != nil, signIns.isEmpty {
                signIns.append(SignInDraft(savedId: nil, loginId: "", ownerId: nil))
            }
            if let v = f["login"] { signIns[0].loginId = v }
            if let v = f["signinOwner"] { signIns[0].ownerId = model.owners.first { $0.name == v }?.id }
        }
        .onChange(of: DemoTour.shared.submit) { save() }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let i = existing {
            name = i.name; url = i.portalURL ?? ""
            signIns = i.signIns.map { SignInDraft(savedId: $0.id, loginId: $0.loginId ?? "", ownerId: $0.ownerId) }
        }
    }

    private func save() {
        let keepURL = !url.trimmingCharacters(in: .whitespaces).isEmpty
        let drafts = keepURL ? signIns : []
        let err = model.tryChange { ledger in
            try ledger.db.tx {
                let inst = try existing.map { try ledger.updateInstitution($0.id, name: name, portalURL: url) }
                    ?? ledger.createInstitution(name: name, portalURL: url)
                let kept = Set(drafts.compactMap(\.savedId))
                for old in inst.signIns where !kept.contains(old.id) { try ledger.deleteSignIn(old.id) }
                for d in drafts {
                    if let id = d.savedId { try ledger.updateSignIn(id, loginId: d.loginId, ownerId: d.ownerId) }
                    else { try ledger.addSignIn(institutionId: inst.id, loginId: d.loginId, ownerId: d.ownerId) }
                }
            }
        }
        if let err { error = err } else { dismiss() }
    }
}
