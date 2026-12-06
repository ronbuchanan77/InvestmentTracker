import AppKit
import InvestmentTrackerCore
import SwiftUI

/// One page for the month: a tile per portal sign-in at the top, every account's balance below.
/// A capture only fills the table; nothing is saved until Save, which records typed and captured balances together.
struct EnterView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let e = model.enter
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                header(e)
                CaptureCard()
                if let f = e.failure { failureBanner(f) }
                NewAccountsCard()
                VStack(alignment: .leading, spacing: 10) { table(e); footer(e) }
            }
            // The same width and margins as the Ledger and Accounts pages, so the three tables line up.
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Enter balances")
        .onAppear { e.loadIfNeeded() }
        .onChange(of: model.revision) { if e.data == nil { e.loadIfNeeded() } }
    }

    /// Laid out like the Ledger's: the month on the left, the month controls on the right.
    private func header(_ e: EnterSession) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Fmt.monthLabel(e.month)).font(.title2.weight(.semibold))
            Spacer()
            Button { switchMonth(e, Fmt.addMonths(e.month, -1)) } label: { Image(systemName: "chevron.left") }.help("Previous month")
            Button { switchMonth(e, Fmt.addMonths(e.month, 1)) } label: { Image(systemName: "chevron.right") }.help("Next month")
                .disabled(e.month >= Fmt.currentMonth())
            Button("Current") { switchMonth(e, Fmt.currentMonth()) }.disabled(e.month == Fmt.currentMonth())
        }
    }

    /// Another month starts from a clean slate, so unsaved balances for this one are saved or discarded first.
    private func switchMonth(_ e: EnterSession, _ m: String) {
        model.confirmLeaving([.enter]) { ok in if ok { e.load(m) } }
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
        }
        .font(.callout).padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.bad.opacity(0.12)))
    }

    /// The same kind of table as the Ledger and Accounts pages, with the same column widths, so the three line up.
    /// It shows every row (the page scrolls, not the table); the total sits under it like the Ledger's.
    private func table(_ e: EnterSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Table(e.rows) {
                TableColumn("Institution") { r in InstitutionPill(r.account.institution) }
                    .width(min: 80, ideal: 100)
                TableColumn("Account") { r in
                    HStack(spacing: 4) {
                        Text(r.account.displayName)
                        if let l4 = r.account.last4, !r.account.displayName.contains(l4) { Text("····\(l4)").foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                }
                .width(min: 150, ideal: 190)
                TableColumn("Owner") { r in
                    Text(r.account.owner).fontWeight(.semibold).foregroundStyle(Theme.owner(r.account.owner))
                }
                .width(50)
                TableColumn("Last month") { r in
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Text(Fmt.money(r.priorCents)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        Button { e.copyFromLast(r.id) } label: { Image(systemName: "arrow.right") }
                            .buttonStyle(.borderless).disabled(r.priorCents == nil)
                            .help("Copy last month's balance for this account")
                            .accessibilityLabel("Copy last month's balance for \(r.account.displayName)")
                    }
                }
                .width(min: 120, ideal: 130)
                TableColumn("Balance") { r in
                    HStack {
                        Spacer(minLength: 0)
                        MoneyField(text: Binding(get: { e.vals[r.id] ?? "" }, set: { e.setValue(r.id, $0) }),
                                   label: "Balance for \(r.account.displayName)",
                                   unset: !e.entered.contains(r.id), invalid: e.errors[r.id] != nil, width: 140)
                            .help(e.errors[r.id] ?? "")
                    }
                }
                .width(min: 130, ideal: 150)
                TableColumn("Status") { r in
                    if let err = e.errors[r.id] {
                        Badge("Not a number", warn: true).help(err)
                    } else if let c = e.captured[r.id] {
                        if c.largeChange {
                            Badge("Large change", warn: true)
                                .help("Read from the portal: \(Fmt.money(c.parsedCents)). More than 20% different from the previous value")
                        } else {
                            Badge("Captured").help("Read from the portal: \(Fmt.money(c.parsedCents))")
                        }
                    }
                }
                .width(min: 80, ideal: 96)
            }
            .fitTableToRows(scrolls: false)
            HStack {
                Text("Total (\(e.rows.count) accounts)").bold()
                Spacer()
                Text(Fmt.money(e.total)).bold().monospacedDigit()
            }
            .padding(.horizontal, 8)
        }
    }

    /// The same bar as the Ledger's: what's still needed on the left, the button on the right.
    private func footer(_ e: EnterSession) -> some View {
        HStack(spacing: 12) {
            if !e.unset.isEmpty {
                Label("\(e.unset.count) account\(e.unset.count > 1 ? "s" : "") still need\(e.unset.count > 1 ? "" : "s") a balance. Type 0 for an empty account.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("\(e.data?.exists == true ? "Replace" : "Save") \(Fmt.monthLabel(e.month))") {
                let m = e.month
                if e.save() { model.showInLedger(m) }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
            .demoTarget("enter:save")
            .disabled(!e.unset.isEmpty || e.rows.isEmpty || !e.busy.isEmpty)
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
            Text("Capture from portals").font(.title3.weight(.semibold))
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
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.35)))
    }

    @ViewBuilder
    private func status(_ p: PortalProfile, active: Bool, res: Staging?) -> some View {
        let portal = model.portal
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
                    Badge("Sum off by \(Fmt.money(abs(c.diffCents ?? 0)))", warn: true)
                        .help("The accounts don't add up to the page total. Check each balance.")
                }
                if !res.warnings.isEmpty {
                    Badge("Check", warn: true).help(res.warnings.joined(separator: "\n"))
                }
                if res.skippedResp > 0 { Text("· RESP ignored").foregroundStyle(.secondary) }
                if !res.missing.isEmpty {
                    Text("· not on the page: \(res.missing.map(\.name).joined(separator: ", "))").foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } else {
            HStack(spacing: 6) {
                Text("Not captured").foregroundStyle(.secondary)
                if p.reader == .generic {
                    let missing = model.unreadableAccounts(p)
                    if !missing.isEmpty {
                        Badge("\(missing.count) can't be read", warn: true)
                            .help("No \"Find on portal page\" text: \(missing.map(\.displayName).joined(separator: ", ")). Add it on the Accounts page, or type these balances below.")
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
                Text("New accounts on the portal").font(.title3.weight(.semibold))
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
                .textFieldStyle(.roundedBorder).frame(width: 180)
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
