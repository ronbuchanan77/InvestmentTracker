import AppKit
import InvestmentTrackerCore
import SwiftUI

/// One page for the month: a tile per portal sign-in at the top, every account's balance below.
/// A capture only fills the table; nothing is saved until Save, which records typed and captured balances together.
struct EnterView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var saveFocused: Bool
    /// The box Tab left for Save, for Shift-Tab to return to.
    @State private var lastBox: NSView?
    @State private var layout = TableLayout()

    var body: some View {
        let e = model.enter
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                let noAccounts = model.accounts.isEmpty
                if noAccounts {
                    NoAccountsYet()
                } else {
                    header(e)
                    if e.showsRestoredNotice { restoredNotice(e) }
                    if let page = e.page { summary(page) }
                }
                // These stay with no accounts too: a portal capture is the other way to add them.
                if let f = e.failure { failureBanner(f) }
                CaptureCard()
                NewAccountsCard()
                if !noAccounts {
                    Card(padding: 0, spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Balances").font(.system(size: 16, weight: .semibold))
                            Spacer()
                            Text("\(e.rows.count) account\(e.rows.count == 1 ? "" : "s")").font(.system(size: 13)).foregroundStyle(Theme.muted)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 16)
                        Divider().overlay(Theme.border)
                        VStack(alignment: .leading, spacing: 12) {
                            if let page = e.page { table(e, page); footer(e, page) }
                        }
                        .padding(12)
                    }
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1240, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Enter balances")
        .onAppear { e.loadIfNeeded() }
        .onChange(of: model.revision) { e.loadIfNeeded() }
    }

    /// The month on the left, the month controls on the right.
    private func header(_ e: EnterSession) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Monthly check-in").font(.system(size: 13)).foregroundStyle(Theme.muted)
                Text(Fmt.monthLabel(e.month)).font(.system(size: 24, weight: .semibold)).tracking(-0.4)
            }
            Spacer()
            Button { switchMonth(e, Fmt.addMonths(e.month, -1)) } label: { Image(systemName: "chevron.left") }.help("Previous month")
            Button { switchMonth(e, Fmt.addMonths(e.month, 1)) } label: { Image(systemName: "chevron.right") }.help("Next month")
                .disabled(e.month >= Fmt.currentMonth())
            Button("Current") { switchMonth(e, Fmt.currentMonth()) }.disabled(e.month == Fmt.currentMonth())
        }
    }

    /// The month at a glance: its total, how much is filled in, where the balances came from, and the year's goal.
    private func summary(_ page: EnterMonth) -> some View {
        let total = page.totalCents, prior = page.priorCents
        let sources = page.sources
        let goal = model.goals.first { String($0.year) == page.month.prefix(4) }
        return StatRow {
            StatCard(title: "\(Fmt.monthLabel(page.month).prefix(3)) total", value: Fmt.money(page.filledCount == 0 ? nil : total, decimals: false)) {
                HStack(spacing: 8) {
                    if let entered = page.enteredCaption {
                        Text(entered)
                    } else if page.isBlank {
                        Text(prior != 0 ? "Last month \(Fmt.money(prior, decimals: false))" : "Nothing entered yet")
                    } else if prior != 0 {
                        ChangeChip(Double(total - prior) / Double(prior))
                        Text("\(Fmt.shortMoney(total - prior)) vs \(Fmt.monthLabel(Fmt.addMonths(page.month, -1)).prefix(3))")
                    } else {
                        Text("No earlier month to compare")
                    }
                }
            }
            StatCard(title: "Accounts filled", value: "\(page.filledCount) of \(page.rows.count)") {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressTrack(fraction: page.rows.isEmpty ? 0 : Double(page.filledCount) / Double(page.rows.count))
                    Text(page.filledCaption)
                }
            }
            StatCard(title: "From portals", value: "\(sources.captured) captured") {
                Text(model.profiles.isEmpty && sources.captured == 0 ? "No portals set up" : page.typedCaption)
            }
            if let goal, let title = page.goalTitle {
                let target = Fmt.money(goal.cents, decimals: false)
                if let entered = page.enteredCaption {
                    StatCard(title: title, trailing: target, value: entered) { EmptyView() }
                } else {
                    let f = Double(total) / Double(goal.cents)
                    StatCard(title: title, trailing: target, value: String(format: "%.1f%%", f * 100)) {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressTrack(fraction: f)
                            Text(goal.cents > total ? "\(Fmt.money(goal.cents - total, decimals: false)) to go" : "Goal reached")
                        }
                    }
                }
            }
        }
    }

    /// Another month shows its own balances, so unsaved ones for this month are saved or discarded first.
    private func switchMonth(_ e: EnterSession, _ m: String) {
        model.confirmLeaving([.enter]) { ok in if ok { e.load(m) } }
    }

    private func restoredNotice(_ e: EnterSession) -> some View {
        HStack {
            Label("Restored your unsaved \(Fmt.monthLabel(e.month)) amounts", systemImage: "arrow.counterclockwise")
            Spacer()
            Button("Clear") { model.revertEnteredBalances() }
        }
        .font(.callout).padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.warnSoft))
    }

    private func failureBanner(_ f: EnterSession.Failure) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(Theme.bad)
            Text(f.text)
            Spacer()
            if let file = f.debugFile {
                Button("Show Page Copy") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    .help("A copy of the page was saved on this Mac for diagnosing the problem.")
            }
            Button("Save Diagnostics…") { model.saveDiagnostics() }
                .help("A text file with every digit replaced by 0 and names redacted, safe to send for a parser fix.")
            Button { model.enter.failure = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                .accessibilityLabel("Dismiss message")
        }
        .font(.callout).padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.badSoft))
    }

    /// The same kind of table as the Ledger and Accounts pages, with the same column widths, so the three line up.
    /// It shows every row (the page scrolls, not the table); the total sits under it like the Ledger's.
    private func table(_ e: EnterSession, _ page: EnterMonth) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Table(page.rows) {
                if !layout.foldsOwnerAndInstitution {
                    TableColumn("Institution") { r in InstitutionPill(r.account.institution) }
                        .width(min: 80, ideal: 100)
                }
                TableColumn("Account") { r in
                    if layout.foldsOwnerAndInstitution {
                        VStack(alignment: .leading, spacing: 3) {
                            accountName(r.account)
                            HStack(spacing: 6) {
                                InstitutionPill(r.account.institution)
                                ownerName(r.account.owner).font(.caption).lineLimit(1).fixedSize()
                            }
                        }
                        .padding(.vertical, 2)
                    } else {
                        accountName(r.account)
                    }
                }
                .width(min: 150, ideal: 190)
                if !layout.foldsOwnerAndInstitution {
                    TableColumn("Owner") { r in ownerName(r.account.owner) }
                        .width(50)
                }
                if layout.showsLastMonth {
                    TableColumn("Last month") { r in
                        HStack(spacing: 6) {
                            Spacer(minLength: 0)
                            Text(Fmt.money(r.priorCents)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                            copyButton(e, page, r)
                        }
                    }
                    .width(min: 120, ideal: 130)
                }
                TableColumn("Balance") { r in
                    HStack {
                        Spacer(minLength: 0)
                        if !layout.showsLastMonth { copyButton(e, page, r) }
                        MoneyField(text: Binding(get: { e.page?.text(r) ?? "" }, set: { e.setValue(r.id, $0) }),
                                   label: page.spokenLabel(r), prompt: "Enter balance",
                                   invalid: page.isInvalid(r), width: 140,
                                    pastLast: { lastBox = $0; saveFocused = e.canSave; return e.canSave })
                    }
                }
                .width(min: layout.showsLastMonth ? 150 : 175, ideal: layout.showsLastMonth ? 150 : 175)
                TableColumn("Status") { r in
                    if let st = page.status(r) {
                        if st.help.isEmpty {
                            Badge(st.text, warn: st.warn)
                        } else {
                            BadgeButton(text: st.text, warn: st.warn, detail: st.help,
                                        label: "\(st.text), \(page.spokenName(r))")
                        }
                    }
                }
                .width(min: 96, ideal: 96)
            }
            .fitTableToRows(scrolls: false)
            HStack {
                Text("Total (\(page.rows.count) accounts)").bold()
                Spacer()
                Text(Fmt.money(page.filledCount == 0 ? nil : page.listedCents)).bold().monospacedDigit()
            }
            .padding(.horizontal, 8)
        }
        .onGeometryChange(for: TableLayout.self) { .enter(width: $0.size.width) } action: { layout = $0 }
    }

    private func accountName(_ a: Account) -> some View {
        HStack(spacing: 4) {
            Text(a.displayName)
            if let l4 = a.last4, !a.displayName.contains(l4) { Text("····\(l4)").foregroundStyle(.secondary) }
        }
        .lineLimit(1)
    }

    private func ownerName(_ owner: String) -> some View {
        Text(owner).fontWeight(.semibold).foregroundStyle(Theme.ownerText(owner))
    }

    private func copyButton(_ e: EnterSession, _ page: EnterMonth, _ r: MonthRow) -> some View {
        Button { e.copyFromLast(r.id) } label: { Image(systemName: "arrow.right") }
            .buttonStyle(.borderless).disabled(r.priorCents == nil)
            .help("Copy last month's balance for this account")
            .accessibilityLabel("Copy last month's balance for \(page.spokenName(r))")
    }

    /// The same bar as the Ledger's: how the page stands on the left, the buttons on the right. A saved month is
    /// corrected like the Ledger; one never saved has the single Save button.
    private func footer(_ e: EnterSession, _ page: EnterMonth) -> some View {
        HStack(spacing: 12) {
            if let f = page.footer {
                switch f.kind {
                case .problem:
                    Label(f.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad)
                case .unsaved:
                    Label(f.text, systemImage: "circle.fill").foregroundStyle(.secondary)
                        .labelStyle(DotLabelStyle(color: Theme.warn))
                case .missing:
                    Label(f.text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.secondary)
                case .saved:
                    Label(f.text, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                }
            }
            Spacer()
            if page.isSaved {
                Button("Revert") { model.revertEnteredBalances() }.disabled(!page.isDirty)
            }
            Button(page.isSaved ? "Save Changes" : "Save \(Fmt.monthLabel(e.month))") {
                model.saveEnteredBalances()
            }
            .buttonStyle(.borderedProminent).controlSize(page.isSaved ? .regular : .large)
            .keyboardShortcut("s", modifiers: .command)
            .demoTarget("enter:save")
            .disabled(!e.canSave)
            .focusable()
            .focused($saveFocused)
            .saveButtonKeys(back: lastBox) { model.saveEnteredBalances() }
        }
        .font(.callout)
        .padding(.horizontal, 8)
    }
}

/// The portal sign-ins. Open one, sign in yourself, and the balances are read as soon as they show.
struct CaptureCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.profiles.isEmpty {
            if !model.accounts.isEmpty {
                Label("To read balances from a website, add its portal address to the institution on the Accounts page (Institutions tab).",
                      systemImage: "globe")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } else {
            card
        }
    }

    private var card: some View {
        Card {
            Text("Capture from portals").font(.system(size: 16, weight: .semibold))
            // Side by side when each tile has room for its whole status line; otherwise one full-width row each,
            // rather than squeezing the text into wrapped, hyphenated scraps.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { tiles(compact: false) }
                HStack(alignment: .top, spacing: 12) { tiles(compact: true) }
                VStack(alignment: .leading, spacing: 8) { tiles(compact: false) }
            }
        }
    }

    private func tiles(compact: Bool) -> some View {
        ForEach(model.profiles) { p in tile(p, compact: compact).frame(maxWidth: .infinity, alignment: .leading) }
    }

    /// One institution: its name, status and buttons on one line, or (compact) stacked so three fit side by side.
    private func tile(_ p: PortalProfile, compact: Bool) -> some View {
        let portal = model.portal, e = model.enter
        let active = portal.profile == p
        let res = e.results[p.id]
        let name = Text(p.label).font(.callout.weight(.semibold)).fixedSize()
        let state = status(p, active: active, res: res).font(.callout).lineLimit(1)
        let buttons = Group {
            if active {
                Button(e.busy == "capture:\(p.id)" ? "Reading…" : "Capture Now") { Task { await e.captureNow(p) } }
                    .disabled(!e.busy.isEmpty)
                    .help("Read the balances from the page now, instead of waiting for automatic capture")
                Button("Close") { portal.stop() }
            } else {
                Button(res == nil ? "Open Portal" : "Open Again") { e.failure = nil; portal.open(p) }
                    .demoTarget("open:\(p.id)")
            }
        }
        return Group {
            if compact {
                VStack(alignment: .leading, spacing: 6) {
                    name
                    state
                    HStack(spacing: 8) { buttons }
                }
            } else {
                HStack(spacing: 10) {
                    name
                    state.frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.page))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
    }

    @ViewBuilder
    private func status(_ p: PortalProfile, active: Bool, res: Staging?) -> some View {
        let portal = model.portal, e = model.enter
        if active {
            HStack(spacing: 6) {
                Circle().fill(portal.state == .signedIn ? Theme.good : Theme.warn).frame(width: 8, height: 8)
                Text(portal.state == .signedIn ? "Signed in · waiting for balances to show" : "Sign in in the portal window")
                if let d = portal.detected, p.reader != .generic, d != p.reader { Badge("Looks like \(d.label)", warn: true) }
            }
        } else if let res {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
                Text("\(res.rows.count) account\(res.rows.count == 1 ? "" : "s") captured")
                if let c = res.checksum, c.ok == false {
                    let off = "Sum off by \(Fmt.money(abs(c.diffCents ?? 0)))"
                    BadgeButton(text: off, warn: true, detail: "The accounts don't add up to the page total. Check each balance.",
                                label: "\(off), \(p.label)")
                }
                if !res.warnings.isEmpty {
                    BadgeButton(text: "Check", warn: true, detail: res.warnings.joined(separator: "\n"), label: "Check, \(p.label)")
                }
                if res.skippedResp > 0 { Text("· RESP ignored").foregroundStyle(.secondary) }
                if !res.missing.isEmpty {
                    Text("· not on the page: \(res.missing.map(\.name).joined(separator: ", "))").foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } else {
            HStack(spacing: 6) {
                Text(e.page?.savedLine(reading: model.readableAccounts(p).map(\.id)) ?? "Not captured").foregroundStyle(.secondary)
                if p.reader == .generic {
                    let missing = model.unreadableAccounts(p)
                    if !missing.isEmpty {
                        let count = "\(missing.count) can't be read"
                        BadgeButton(text: count, warn: true,
                                    detail: "No \"Find on portal page\" text: \(missing.map(\.displayName).joined(separator: ", ")). Add it on the Accounts page, or type these balances below.",
                                    label: "\(count), \(p.label)")
                    }
                }
            }
        }
    }
}

/// Accounts a portal showed that the ledger doesn't know: register them, or say which existing account they are.
struct NewAccountsCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let e = model.enter
        let pending = model.profiles.flatMap { p in
            (e.results[p.id]?.rows ?? []).filter { !$0.registered }.map { (p, $0) }
        }
        if !pending.isEmpty {
            Card {
                Text("New accounts on the portal").font(.system(size: 16, weight: .semibold))
                Text(pending.contains { p, _ in !notFound(p).isEmpty }
                     ? "Add each one to the ledger, or, if you already added it by hand, choose it under Already Added As."
                     : "Add each one to the ledger.").font(.callout).foregroundStyle(.secondary)
                ForEach(pending, id: \.1.key) { p, r in row(p, r) }
            }
        }
    }

    /// Accounts at this portal's institution that the capture didn't find: a new account on the page may be one of them.
    private func notFound(_ p: PortalProfile) -> [Account] {
        let found = Set((model.enter.results[p.id]?.rows ?? []).compactMap(\.accountId))
        return model.accounts.filter { $0.institutionId == p.institutionId && !found.contains($0.id) }
    }

    private func row(_ p: PortalProfile, _ r: StagingRow) -> some View {
        let e = model.enter
        let form = e.regForm(r, p)
        let existing = notFound(p)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.name)
                Text("\(p.label) · \(Fmt.money(r.parsedCents))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(width: 190, alignment: .leading)
            TextField("Name", text: Binding(get: { form.name }, set: { e.reg[r.key] = ($0, form.owner) }))
                .textFieldStyle(.roundedBorder).inputOutline().frame(width: 180)
            Picker("Owner", selection: Binding(get: { form.owner }, set: { e.reg[r.key] = (form.name, $0) })) {
                Text("Choose…").tag("")
                ForEach(model.owners) { Text($0.name).tag($0.name) }
            }
            .frame(width: 140)
            Button("Add Account") { e.register(p, r) }.disabled(form.owner.isEmpty)
            Spacer()
            // An account added by hand before the portal was read: link to it instead of adding a duplicate.
            if !existing.isEmpty {
                Menu("Already Added As…") {
                    ForEach(existing) { a in Button(a.displayName) { e.map(p, r, to: a.id) } }
                }
                .fixedSize()
                .help("This is an account you already added at \(p.label). It will be found by its number on the portal from now on.")
            }
        }
        .font(.callout)
    }
}
