import InvestmentTrackerCore
import SwiftUI

/// First-run setup: owners → institutions → accounts, then the first month. Opens by itself on a new ledger, and
/// again from File ▸ Setup Assistant…. Everything it adds is saved as it goes, so closing it part way loses nothing.
struct SetupAssistant: View {
    enum Step: Int, CaseIterable {
        case welcome, owners, institutions, accounts, done
        var title: String {
            switch self {
            case .welcome: "Welcome"
            case .owners: "Owners"
            case .institutions: "Institutions"
            case .accounts: "Accounts"
            case .done: "Ready"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var step: Step = .welcome
    @State private var editingInstitution: InstitutionEditorSheet.Target?
    @State private var editingAccount: AccountEditorSheet.Target?
    @State private var ownerDraft = OwnerDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            progress.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer.padding(16)
        }
        .frame(width: 820, height: 600)
        .sheet(item: $editingInstitution) { InstitutionEditorSheet(target: $0) }
        .sheet(item: $editingAccount) { AccountEditorSheet(target: $0) }
        .modifier(ErrorAlert())
    }

    /// The steps across the top, the current one highlighted and finished ones ticked.
    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.self) { s in
                HStack(spacing: 5) {
                    Image(systemName: s.rawValue < step.rawValue ? "checkmark.circle.fill" : "\(s.rawValue + 1).circle\(s == step ? ".fill" : "")")
                        .foregroundStyle(s.rawValue <= step.rawValue ? Theme.accent : .secondary)
                    Text(s.title).fontWeight(s == step ? .semibold : .regular)
                        .foregroundStyle(s == step ? .primary : .secondary)
                }
                if s != .done { Rectangle().fill(.quaternary).frame(width: 22, height: 1) }
            }
        }
        .font(.callout)
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome:
            Text("Set up Investment Tracker").font(.title.weight(.semibold))
            Text("Investment Tracker records each account's balance once a month and charts your net worth over time. Everything stays in one file on this Mac.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                bullet("person.2", "Owners", "who owns the accounts: you, a partner, and Joint for shared ones.")
                bullet("building.columns", "Institutions", "where the accounts are held, with the portal address you sign in at, if any.")
                bullet("list.bullet.rectangle", "Accounts", "each account to track, and how to find it on its portal page.")
            }
            .padding(.top, 4)
            Text("You can change any of this later on the Accounts page.").foregroundStyle(.secondary)
        case .owners:
            header("Who owns the accounts?", "Add each person, plus a Joint owner if you have shared accounts. Add at least one to continue.")
            OwnersEditor(embedded: true, draft: ownerDraft)
        case .institutions:
            header("Where are the accounts held?", "Add each bank, brokerage, pension plan or other institution. Add at least one to continue.")
            InstitutionsEditor(editing: $editingInstitution, embedded: true)
        case .accounts:
            header("Which accounts do you want to track?", "Add them here, or skip this step: when you capture a Sun Life or Aligned portal, each account it lists that isn't here yet is offered to add in one click. Accounts at any other portal, or with no portal, need adding here or on the Accounts page, with the text that finds them on the portal page.")
            accountsList
        case .done:
            Text("You're set up").font(.title.weight(.semibold))
            Text("\(count(model.owners.count, "owner")), \(count(model.institutions.count, "institution")) and \(count(model.accounts.count, "account")).")
            Text(model.accounts.isEmpty
                 ? "Next, open a portal on Enter balances and sign in: the accounts it finds are offered to add. Accounts can also be added on the Accounts page. Back up from File ▸ Back Up… once you have a few months in."
                 : "Next, enter this month's balances: open a portal to have them read for you, or type them in. Back up from File ▸ Back Up… once you have a few months in.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var accountsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.accounts.isEmpty {
                Text("No accounts yet.").foregroundStyle(.secondary).padding(.vertical, 6)
            } else {
                Table(model.accounts) {
                    TableColumn("Institution") { a in InstitutionPill(a.institution) }.width(min: 90, ideal: 120)
                    TableColumn("Account") { a in Text(a.name) }.width(min: 120, ideal: 180)
                    TableColumn("Owner") { a in Text(a.owner).fontWeight(.semibold).foregroundStyle(Theme.ownerText(a.owner)) }.width(70)
                    TableColumn("Tax bucket") { a in Text(a.taxBucket).foregroundStyle(.secondary) }.width(min: 80, ideal: 110)
                    TableColumn("Found by") { a in Text(maskedMatchText(a.matchText) ?? "—").foregroundStyle(.secondary) }.width(min: 70, ideal: 90)
                    TableColumn("") { a in Button("Edit") { editingAccount = .edit(a.id) }
                        .accessibilityLabel("Edit \(a.spokenName(among: model.accounts))") }.width(44)
                }
                .fitTableToRows(scrolls: false)
            }
            Button { editingAccount = .new } label: { Label("Add Account", systemImage: "plus") }
        }
    }

    private var footer: some View {
        HStack {
            if step != .done {
                Button("Skip Setup") { model.finishSetup() }
                    .help("Close the assistant. Owners, institutions and accounts can be added on the Accounts page.")
            }
            Spacer()
            if let hint = blocker { Text(hint).font(.callout).foregroundStyle(.secondary) }
            if step != .welcome {
                Button("Back") { step = Step(rawValue: step.rawValue - 1) ?? .welcome }
            }
            if step == .done {
                Button("Enter Balances") {
                    model.finishSetup()
                    model.section = .enter
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            } else {
                Button(step == .welcome ? "Get Started" : "Continue", action: advance)
                    // While an owner is being typed, Return belongs to the box, which adds it.
                    .keyboardShortcut(step == .owners && !ownerDraft.isEmpty ? nil : .defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(blocker != nil)
            }
        }
    }

    /// Goes to the next step, first adding an owner typed but not yet added. Stays if that owner can't be added.
    private func advance() {
        if step == .owners, ownerDraft.hasName, !ownerDraft.add(to: model) { return }
        step = Step(rawValue: step.rawValue + 1) ?? .done
    }

    /// Why Continue is off on this step, if it is.
    private var blocker: String? {
        switch step {
        case .owners where model.owners.isEmpty && !ownerDraft.hasName: "Add an owner to continue."
        case .institutions where model.institutions.isEmpty: "Add an institution to continue."
        default: nil
        }
    }

    private func header(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bullet(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 22)
            Text("\(Text(title).bold()): \(text)")
        }
    }

    private func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
}

/// Shows the model's error message as an alert. Attached to the main window and to sheets, since an alert on the
/// window can't appear over a sheet.
struct ErrorAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    /// Off on the main window while the setup assistant is up, so only one of them shows the alert.
    var active = true
    func body(content: Content) -> some View {
        content.alert("Something went wrong", isPresented: Binding(get: { active && model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}
