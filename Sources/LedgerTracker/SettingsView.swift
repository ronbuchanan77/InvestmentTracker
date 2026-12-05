import LedgerCore
import SwiftUI

/// The Settings page (sidebar, or ⌘,): annual goals and portal capture settings, all stored in the ledger.
/// Add a Card here for each new group of settings.
struct SettingsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Settings are saved in the ledger itself, so they travel with every backup.")
                    .font(.callout).foregroundStyle(.secondary)
                Card { GoalsSettings() }
                Card { CaptureSettings() }
            }
            .padding(20)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .navigationTitle("Settings")
    }
}

// ---------- annual goals ----------

struct GoalsSettings: View {
    @Environment(AppModel.self) private var model
    /// The goal being edited in the sheet; a goal with year 0 means "new".
    @State private var editing: AnnualGoal?
    @State private var deleting: AnnualGoal?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .sheet(item: $editing) { g in GoalSheet(goal: g.year == 0 ? nil : g) }
            .confirmationDialog("Delete the \(deleting.map { String($0.year) } ?? "") goal?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                presenting: deleting) { g in
                Button("Delete Goal", role: .destructive) { model.change { try $0.deleteGoal(year: g.year) } }
            } message: { g in
                Text("The \(Fmt.money(g.cents, decimals: false)) goal for \(String(g.year)) will be removed. Balances are not affected.")
            }
    }

    @ViewBuilder
    private var content: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Annual goals").font(.title3.weight(.semibold))
            Spacer()
            Button { editing = AnnualGoal(year: 0, cents: 0) } label: { Label("Add Goal", systemImage: "plus") }
        }
        Text("A goal is the total balance you want at the end of a year (the December snapshot). Goals show as a dashed gold line on the dashboard's Net worth chart (1Y and longer) and on the Projection chart.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

        let results = goalResults(model.goals, series: model.series)
        if results.isEmpty {
            Text("No goals yet. Add one for this year, past years to see how you did, or future years to plan ahead.")
                .foregroundStyle(.secondary).padding(.vertical, 6)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("Year"); Text("Goal").gridColumnAlignment(.trailing)
                    Text("Actual").gridColumnAlignment(.trailing)
                    Text("vs target").gridColumnAlignment(.trailing)
                    Text("Result"); Text("")
                }
                .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                Divider()
                ForEach(results) { r in
                    GridRow {
                        Text(String(r.goal.year)).fontWeight(.semibold)
                        Text(Fmt.money(r.goal.cents, decimals: false))
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(r.actualCents.map { Fmt.money($0, decimals: false) } ?? "—")
                            if let m = r.actualMonth, !m.hasSuffix("-12") {
                                Text("as of \(Fmt.monthLabel(m))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(r.differenceCents.map { Fmt.signedMoney($0, decimals: false) } ?? "—")
                            .foregroundStyle(r.differenceCents.map { Theme.change($0) } ?? .secondary)
                        GoalStatusBadge(result: r)
                        HStack(spacing: 4) {
                            Button { editing = r.goal } label: { Image(systemName: "pencil") }.help("Edit the \(String(r.goal.year)) goal")
                            Button { deleting = r.goal } label: { Image(systemName: "trash") }.help("Delete the \(String(r.goal.year)) goal")
                        }
                        .buttonStyle(.borderless)
                    }
                    .monospacedDigit()
                }
            }
            Text("A finished year is measured against its goal. The year under way is measured against where the goal line is for its latest month.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct GoalStatusBadge: View {
    let result: GoalResult
    var body: some View {
        let (text, color): (String, Color) = switch result.status {
        case .met: ("Met", Theme.good)
        case .missed: ("Missed", Theme.bad)
        case .ahead: ("On track", Theme.good)
        case .behind: ("Behind", Theme.warn)
        case .upcoming: ("Upcoming", .secondary)
        }
        let pct = result.fractionOfGoal.map { " · \(Int(($0 * 100).rounded()))%" } ?? ""
        Text(text + pct)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.14)))
            .help(result.fractionOfGoal.map { "\(Int(($0 * 100).rounded()))% of the year-end goal" } ?? "")
    }
}

/// Add or edit one year's goal.
struct GoalSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let goal: AnnualGoal?
    @State private var year = ""
    @State private var amount = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(goal == nil ? "Add an annual goal" : "Edit the \(String(goal!.year)) goal").font(.headline)
            Form {
                TextField("Year", text: $year, prompt: Text("2027")).monospacedDigit()
                TextField("Goal at year end", text: $amount, prompt: Text("$1,000,000"))
                    .monospacedDigit()
                    .onSubmit { amount = Fmt.tidyMoneyInput(amount) }
            }
            Text("The total balance you want in that year's December snapshot.").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(Theme.bad).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(goal == nil ? "Add Goal" : "Save", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            if let goal {
                year = String(goal.year)
                amount = Fmt.money(goal.cents, decimals: false)
            } else {
                // Suggest the first year from this one on that has no goal yet.
                let taken = Set(model.goals.map(\.year))
                var y = Int(Fmt.currentMonth().prefix(4))!
                while taken.contains(y) { y += 1 }
                year = String(y)
            }
        }
    }

    private func save() {
        guard let y = Int(year.trimmingCharacters(in: .whitespaces)), GOAL_YEARS.contains(y) else {
            error = "Enter a four-digit year, for example 2027."; return
        }
        guard let cents = Fmt.parseCents(amount), cents > 0 else { error = "Enter the goal in dollars, for example 1,250,000."; return }
        guard let ledger = model.ledger else { return }
        do {
            try ledger.saveGoal(year: y, cents: cents, replacing: goal?.year)
            try model.reload()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

// ---------- portal capture ----------

struct CaptureSettings: View {
    @Environment(AppModel.self) private var model
    @State private var tolerance = ""
    @State private var ron = ""
    @State private var mel = ""
    @State private var message: String?
    @State private var error: String?

    var body: some View {
        Text("Portal capture").font(.title3.weight(.semibold))
        Form {
            TextField("Sun Life sum check tolerance", text: $tolerance)
                .monospacedDigit()
            TextField("Ron's name as shown on Aligned", text: $ron)
            TextField("Mel's name as shown on Aligned", text: $mel)
        }
        .frame(maxWidth: 520)
        Text("The tolerance is how far Sun Life's accounts may differ from its page total. Holder names are matched on the Aligned page to assign Ron or Mel, and are redacted from diagnostics files.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if let error { Text(error).foregroundStyle(Theme.bad) }
        HStack {
            Button("Save", action: save)
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .onAppear(perform: load)
        .onChange(of: model.revision) { load() } // a restore brings other settings
    }

    private func load() {
        guard let cfg = model.attempt({ try $0.captureConfig() }) else { return }
        tolerance = Fmt.money(Int64(cfg.toleranceCents))
        ron = cfg.names["Ron"] ?? ""
        mel = cfg.names["Mel"] ?? ""
    }

    private func save() {
        message = nil
        guard let cents = Fmt.parseCents(tolerance) else { error = "Enter the tolerance as dollars, for example 0.05."; return }
        guard cents <= 100_000 else { error = "Tolerance must be between $0.00 and $1,000.00."; return }
        guard let ledger = model.ledger else { return }
        do {
            try ledger.saveSettings(toleranceCents: Int(cents), holderRon: ron, holderMel: mel)
            error = nil
            load()
            message = "Saved."
        } catch { self.error = error.localizedDescription }
    }
}
