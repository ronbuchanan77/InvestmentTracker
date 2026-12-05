import InvestmentTrackerCore
import SwiftUI

// The Settings page (sidebar, or ⌘,). Every section edits one draft, and the bar at the bottom saves or reverts all of
// it at once, so no section looks as if it saves on its own. The draft lives on the model, so it survives switching
// pages; the sidebar marks Settings while anything is unsaved. Add a SettingsSection for each new group of settings.

/// What the Settings page edits. Text fields are kept as typed and checked when saving.
struct SettingsDraft: Equatable {
    var goals: [AnnualGoal]
    var planYears: [PlanYear]
    var growth: String
    var standard: String
    var horizon: Int
    var tolerance: String
    var ron: String
    var mel: String

    /// The values a draft stands for, once checked.
    struct Values: Equatable {
        var goals: [AnnualGoal]
        var plan: SavingsPlan
        var toleranceCents: Int
        var ron: String
        var mel: String
    }

    init(goals: [AnnualGoal], plan: SavingsPlan, capture: (toleranceCents: Int, names: [String: String])) {
        self.goals = goals
        planYears = plan.years
        growth = SavingsPlan.percent(plan.yearlyReturn).replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "−", with: "-")
        standard = Fmt.money(plan.standardYearlyCents, decimals: false)
        horizon = plan.horizonYears
        tolerance = Fmt.money(Int64(capture.toleranceCents))
        ron = capture.names["Ron"] ?? ""
        mel = capture.names["Mel"] ?? ""
    }

    var growthRate: Double? {
        Double(growth.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "−", with: "-").trimmingCharacters(in: .whitespaces))
            .map { $0 / 100 }
    }

    /// Problems to fix before saving, one per field.
    var problems: [String] {
        var p: [String] = []
        if growthRate.map({ !SavingsPlan.returnRange.contains($0) }) ?? true { p.append("Growth rate: enter a number between −50 and 50.") }
        if Fmt.parseCents(standard) == nil { p.append("Standard savings: enter an amount in dollars, like 50,000.") }
        if (Fmt.parseCents(tolerance) ?? .max) > 100_000 { p.append("Sum check tolerance: enter between $0.00 and $1,000.00.") }
        if ron.trimmingCharacters(in: .whitespaces).isEmpty || mel.trimmingCharacters(in: .whitespaces).isEmpty {
            p.append("Holder names can't be empty.")
        }
        return p
    }

    var values: Values? {
        guard problems.isEmpty, let rate = growthRate, let std = Fmt.parseCents(standard), let tol = Fmt.parseCents(tolerance) else { return nil }
        return Values(goals: goals.sorted { $0.year < $1.year },
                      plan: SavingsPlan(yearlyReturn: rate, standardYearlyCents: std, years: planYears, horizonYears: horizon),
                      toleranceCents: Int(tol),
                      ron: ron.trimmingCharacters(in: .whitespaces), mel: mel.trimmingCharacters(in: .whitespaces))
    }
}

extension AppModel {
    /// The Settings page as saved in the ledger.
    var savedSettings: SettingsDraft {
        let capture = (try? ledger?.captureConfig()) ?? (toleranceCents: 5, names: [:])
        return SettingsDraft(goals: goals, plan: plan, capture: capture)
    }

    /// True when the Settings page has edits that differ from what's saved.
    var settingsDirty: Bool {
        guard let d = settingsDraft else { return false }
        guard let v = d.values else { return true }
        return v != savedSettings.values
    }

    func saveSettings() -> String? {
        guard let d = settingsDraft else { return nil }
        guard let v = d.values else { return d.problems.first }
        guard let ledger else { return nil }
        do {
            try ledger.saveAllSettings(goals: v.goals, plan: v.plan, toleranceCents: v.toleranceCents, holderRon: v.ron, holderMel: v.mel)
            try reload()
            settingsDraft = nil
            return nil
        } catch { return error.localizedDescription }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var saveError: String?
    @State private var justSaved = false

    var body: some View {
        let saved = model.savedSettings
        let draft = Binding<SettingsDraft>(get: { model.settingsDraft ?? saved }, set: { model.settingsDraft = $0; justSaved = false })
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsSection(symbol: "flag.checkered", tint: Theme.goal, title: "Annual goals",
                                subtitle: "The total balance you want at the end of each year. Drawn as the dashed gold goal line on the Net worth chart (1Y and longer) and the Projection chart.") {
                    GoalsSettings(draft: draft)
                }
                SettingsSection(symbol: "chart.line.uptrend.xyaxis", tint: Theme.palette[2], title: "Savings plan",
                                subtitle: "Drives the Savings plan line on the Projection tab: what you add each year, any lump sums, and how fast the balance grows.") {
                    PlanSettings(draft: draft)
                }
                SettingsSection(symbol: "globe", tint: Theme.accent, title: "Portal capture",
                                subtitle: "How captured Sun Life and Aligned pages are checked and matched to owners.") {
                    CaptureSettings(draft: draft)
                }
                Text("Settings are saved in the ledger itself, so they travel with every backup.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { saveBar(draft.wrappedValue) }
        .navigationTitle("Settings")
        .onChange(of: model.revision) { if !model.settingsDirty { model.settingsDraft = nil } }
    }

    /// One bar for the whole page, so it's clear Save covers every section.
    private func saveBar(_ draft: SettingsDraft) -> some View {
        let dirty = model.settingsDirty
        let problem = dirty ? draft.problems.first : nil
        return HStack(spacing: 12) {
            if let message = saveError ?? problem {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad)
            } else if dirty {
                Label("You have unsaved changes", systemImage: "circle.fill")
                    .foregroundStyle(.secondary)
                    .labelStyle(DotLabelStyle(color: Theme.warn))
            } else {
                Label(justSaved ? "Saved" : "All changes saved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(justSaved ? Theme.good : .secondary)
            }
            Spacer()
            Button("Revert") { model.settingsDraft = nil; saveError = nil }
                .disabled(!dirty)
            Button("Save Changes") {
                saveError = model.saveSettings()
                justSaved = saveError == nil
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!dirty || problem != nil)
        }
        .font(.callout)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct DotLabelStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 7, height: 7); configuration.title }
    }
}

/// A titled card with a tinted icon, used for each group of settings.
struct SettingsSection<Content: View, Accessory: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(symbol: String, tint: Color, title: String, subtitle: String,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.symbol = symbol; self.tint = tint; self.title = title; self.subtitle = subtitle
        self.accessory = accessory(); self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                accessory
            }
            Divider()
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.12)))
    }
}

/// A small header above a list inside a section, with an add button.
private struct ListHeader: View {
    let title: String
    let add: String
    let action: () -> Void
    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Button(action: action) { Label(add, systemImage: "plus") }.controlSize(.small)
        }
    }
}

private struct RowButtons: View {
    let name: String
    let edit: () -> Void
    let delete: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Button(action: edit) { Image(systemName: "pencil") }.help("Edit \(name)")
            Button(action: delete) { Image(systemName: "trash") }.help("Remove \(name)")
        }
        .buttonStyle(.borderless)
    }
}

private struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

// ---------- annual goals ----------

struct GoalsSettings: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: SettingsDraft
    /// The goal being edited in the sheet; a goal with year 0 means "new".
    @State private var editing: AnnualGoal?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ListHeader(title: "Goals by year", add: "Add Goal") { editing = AnnualGoal(year: 0, cents: 0) }
            let results = goalResults(draft.goals, series: model.series)
            if results.isEmpty {
                EmptyNote(text: "No goals yet. Add one for this year, for past years to see how you did, or for future years to plan ahead.")
            } else {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Text("Year"); Text("Goal").gridColumnAlignment(.trailing)
                        Text("Actual").gridColumnAlignment(.trailing)
                        Text("vs target").gridColumnAlignment(.trailing)
                        Text("Result"); Text("")
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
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
                            RowButtons(name: "the \(String(r.goal.year)) goal",
                                       edit: { editing = r.goal },
                                       delete: { draft.goals.removeAll { $0.year == r.goal.year } })
                        }
                        .monospacedDigit()
                    }
                }
                Text("A finished year is measured against its goal; the year under way against where the goal line is for its latest month.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $editing) { g in
            GoalSheet(goal: g.year == 0 ? nil : g, taken: Set(draft.goals.map(\.year))) { new in
                draft.goals.removeAll { $0.year == new.year || $0.year == g.year }
                draft.goals.append(new)
                draft.goals.sort { $0.year < $1.year }
            }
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

/// Add or edit one year's goal. Changes go into the page's draft; Save Changes writes them.
struct GoalSheet: View {
    @Environment(\.dismiss) private var dismiss
    let goal: AnnualGoal?
    /// Years that already have a goal.
    let taken: Set<Int>
    let done: (AnnualGoal) -> Void
    @State private var year = ""
    @State private var amount = ""
    @State private var error: String?

    var body: some View {
        SheetFrame(title: goal == nil ? "Add an annual goal" : "Edit the \(String(goal!.year)) goal",
                   action: goal == nil ? "Add Goal" : "Done", error: error, apply: apply) {
            TextField("Year", text: $year, prompt: Text("2027")).monospacedDigit()
            TextField("Goal at year end", text: $amount, prompt: Text("$1,000,000"))
                .monospacedDigit()
                .onSubmit { amount = Fmt.tidyMoneyInput(amount) }
        } note: {
            Text("The total balance you want in that year's December snapshot.")
        }
        .onAppear {
            if let goal {
                year = String(goal.year)
                amount = Fmt.money(goal.cents, decimals: false)
            } else {
                year = String(firstFreeYear(after: Int(Fmt.currentMonth().prefix(4))!, taken: taken))
            }
        }
    }

    private func apply() {
        guard let y = Int(year.trimmingCharacters(in: .whitespaces)), GOAL_YEARS.contains(y) else {
            error = "Enter a four-digit year, for example 2027."; return
        }
        if y != goal?.year, taken.contains(y) { error = "There is already a goal for \(String(y)). Edit that one instead."; return }
        guard let cents = Fmt.parseCents(amount), cents > 0 else { error = "Enter the goal in dollars, for example 1,250,000."; return }
        done(AnnualGoal(year: y, cents: cents))
        dismiss()
    }
}

private func firstFreeYear(after start: Int, taken: Set<Int>) -> Int {
    var y = start
    while taken.contains(y) { y += 1 }
    return y
}

/// The common layout of the small add/edit sheets.
private struct SheetFrame<Fields: View, Note: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let action: String
    let error: String?
    let apply: () -> Void
    @ViewBuilder var fields: Fields
    @ViewBuilder var note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            Form { fields }
            note.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(Theme.bad).font(.callout) }
            HStack {
                Text("Saved with Save Changes on the Settings page.").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action, action: apply).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

// ---------- savings plan ----------

struct PlanSettings: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: SettingsDraft
    @State private var editing: PlanYear?

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                                 "October", "November", "December"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                tile("Growth rate", "Yearly return on the whole balance, compounded monthly.") {
                    HStack(spacing: 4) {
                        TextField("", text: $draft.growth, prompt: Text("5")).frame(width: 64).multilineTextAlignment(.trailing)
                        Text("% a year").foregroundStyle(.secondary)
                    }
                }
                tile("Standard savings", "Added every year in 12 equal parts, unless a year below says otherwise.") {
                    HStack(spacing: 4) {
                        TextField("", text: $draft.standard, prompt: Text("$50,000")).frame(width: 110).multilineTextAlignment(.trailing)
                            .onSubmit { draft.standard = Fmt.money(Fmt.parseCents(draft.standard) ?? 0, decimals: false) }
                        Text("a year").foregroundStyle(.secondary)
                    }
                }
                tile("Look ahead", "How far the Projection tab projects.") {
                    Stepper(value: $draft.horizon, in: SavingsPlan.horizonRange) {
                        Text("\(draft.horizon) \(draft.horizon == 1 ? "year" : "years")").monospacedDigit()
                    }
                }
            }
            .monospacedDigit()

            ListHeader(title: "Year by year", add: "Add Year") {
                let first = Int(Fmt.currentMonth().prefix(4))!
                editing = PlanYear(year: firstFreeYear(after: first, taken: Set(draft.planYears.map(\.year))),
                                   regularCents: Fmt.parseCents(draft.standard) ?? 0)
                editingIsNew = true
            }
            if draft.planYears.isEmpty {
                EmptyNote(text: "Every year saves the standard amount. Add a year to save a different amount, or to add a lump sum such as a bonus or an inheritance, or to take money out for a big purchase.")
            } else {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Text("Year"); Text("Saved over year").gridColumnAlignment(.trailing)
                        Text("Lump sum").gridColumnAlignment(.trailing)
                        Text("Total for year").gridColumnAlignment(.trailing)
                        Text("")
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Divider()
                    ForEach(draft.planYears) { y in
                        GridRow {
                            Text(String(y.year)).fontWeight(.semibold)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(Fmt.money(y.regularCents, decimals: false))
                                Text("\(Fmt.money(y.regularCents / 12, decimals: false)) a month").font(.caption).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .trailing, spacing: 1) {
                                if y.lumpCents == 0 {
                                    Text("—").foregroundStyle(.secondary)
                                } else {
                                    Text(Fmt.signedMoney(y.lumpCents, decimals: false)).foregroundStyle(Theme.change(y.lumpCents))
                                    Text("in \(Self.months[y.lumpMonth - 1])").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Text(Fmt.signedMoney(y.totalCents, decimals: false)).fontWeight(.semibold)
                            RowButtons(name: String(y.year),
                                       edit: { editingIsNew = false; editing = y },
                                       delete: { draft.planYears.removeAll { $0.year == y.year } })
                        }
                        .monospacedDigit()
                    }
                }
            }
            preview
        }
        .sheet(item: $editing) { y in
            PlanYearSheet(year: y, isNew: editingIsNew, taken: Set(draft.planYears.map(\.year))) { new in
                draft.planYears.removeAll { $0.year == new.year || $0.year == y.year }
                draft.planYears.append(new)
                draft.planYears.sort { $0.year < $1.year }
            }
        }
    }

    @State private var editingIsNew = false

    /// Where the plan line ends with the settings as they stand, so changes can be judged before saving.
    @ViewBuilder
    private var preview: some View {
        if let v = draft.values, let p = buildProjection(model.series, plan: v.plan) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Theme.palette[2])
                Text("With this plan: \(Text(Fmt.money(p.finalPlan, decimals: false)).bold()) by \(Fmt.monthLabel(p.months.last!))")
                if v.plan != model.plan, let before = buildProjection(model.series, plan: model.plan), before.months.last == p.months.last {
                    Text("(\(Fmt.signedMoney(p.finalPlan - before.finalPlan, decimals: false)) vs saved)").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Projection") { model.section = .dashboard; UserDefaults.standard.set("Projection", forKey: "dashboardTab") }
                    .buttonStyle(.link)
            }
            .font(.callout).monospacedDigit()
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.palette[2].opacity(0.08)))
        }
    }

    private func tile<C: View>(_ title: String, _ help: String, @ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold))
            control()
            Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.background))
    }
}

/// Add or edit one year of the savings plan.
struct PlanYearSheet: View {
    @Environment(\.dismiss) private var dismiss
    let year: PlanYear
    let isNew: Bool
    let taken: Set<Int>
    let done: (PlanYear) -> Void
    @State private var yearText = ""
    @State private var regular = ""
    @State private var lump = ""
    @State private var takeOut = false
    @State private var month = 1
    @State private var error: String?

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                                 "October", "November", "December"]

    var body: some View {
        SheetFrame(title: isNew ? "Add a year to the plan" : "Edit \(String(year.year))",
                   action: isNew ? "Add Year" : "Done", error: error, apply: apply) {
            TextField("Year", text: $yearText, prompt: Text("2027")).monospacedDigit()
            TextField("Saved over the year", text: $regular, prompt: Text("$50,000"))
                .monospacedDigit()
                .onSubmit { regular = Fmt.money(Fmt.parseCents(regular) ?? 0, decimals: false) }
            Section("Lump sum (optional)") {
                Picker("Type", selection: $takeOut) {
                    Text("Add").tag(false)
                    Text("Take out").tag(true)
                }
                .pickerStyle(.segmented)
                TextField("Amount", text: $lump, prompt: Text("$0")).monospacedDigit()
                Picker("Month", selection: $month) {
                    ForEach(1...12, id: \.self) { Text(Self.months[$0 - 1]).tag($0) }
                }
            }
        } note: {
            Text("The amount saved over the year replaces the standard savings for that year and is added in 12 equal parts. A lump sum lands all at once in its month, such as a bonus, or a withdrawal for a big purchase.")
        }
        .onAppear {
            yearText = String(year.year)
            regular = Fmt.money(year.regularCents, decimals: false)
            lump = year.lumpCents == 0 ? "" : Fmt.money(abs(year.lumpCents), decimals: false)
            takeOut = year.lumpCents < 0
            month = year.lumpMonth
        }
    }

    private func apply() {
        guard let y = Int(yearText.trimmingCharacters(in: .whitespaces)), GOAL_YEARS.contains(y) else {
            error = "Enter a four-digit year, for example 2027."; return
        }
        if (isNew || y != year.year), taken.contains(y) { error = "\(String(y)) is already in the plan. Edit that one instead."; return }
        guard let reg = Fmt.parseCents(regular) else { error = "Enter what's saved over the year in dollars, or 0."; return }
        let l: Int64
        if lump.trimmingCharacters(in: .whitespaces).isEmpty { l = 0 }
        else if let c = Fmt.parseCents(lump) { l = takeOut ? -c : c }
        else { error = "Enter the lump sum in dollars, for example 25,000."; return }
        done(PlanYear(year: y, regularCents: reg, lumpCents: l, lumpMonth: month))
        dismiss()
    }
}

// ---------- portal capture ----------

struct CaptureSettings: View {
    @Binding var draft: SettingsDraft

    var body: some View {
        Form {
            TextField("Sun Life sum check tolerance", text: $draft.tolerance)
                .monospacedDigit()
                .onSubmit { draft.tolerance = Fmt.tidyMoneyInput(draft.tolerance) }
            TextField("Ron's name as shown on Aligned", text: $draft.ron)
            TextField("Mel's name as shown on Aligned", text: $draft.mel)
        }
        .formStyle(.columns)
        .frame(maxWidth: 560, alignment: .leading)
        Text("The tolerance is how far Sun Life's accounts may differ from its page total. Holder names are matched on the Aligned page to assign Ron or Mel, and are redacted from diagnostics files.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
