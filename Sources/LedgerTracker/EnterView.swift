import AppKit
import LedgerCore
import SwiftUI

/// One page for the month: three portal captures at the top, every account's balance below.
/// A capture only fills the table; nothing is saved until Save, which records typed and captured balances together.
struct EnterView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let e = model.enter
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(e)
                CaptureCard()
                if let f = e.failure { failureBanner(f) }
                NewAccountsCard()
                Card { table(e) }
                footer(e)
            }
            .padding(20)
        }
        .navigationTitle("Enter balances")
        .onAppear { e.loadIfNeeded() }
        .onChange(of: model.revision) { if e.data == nil { e.loadIfNeeded() } }
    }

    private func header(_ e: EnterSession) -> some View {
        HStack(spacing: 10) {
            Button { e.load(Fmt.addMonths(e.month, -1)) } label: { Image(systemName: "chevron.left") }.help("Previous month")
            Text(Fmt.monthLabel(e.month)).font(.title2.weight(.semibold)).frame(minWidth: 110)
            Button { e.load(Fmt.addMonths(e.month, 1)) } label: { Image(systemName: "chevron.right") }.help("Next month")
            Button("Current") { e.load(Fmt.currentMonth()) }.disabled(e.month == Fmt.currentMonth())
        }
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

    private func table(_ e: EnterSession) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
            GridRow {
                Text("Institution"); Text("Account"); Text("Owner")
                Text("Last month").gridColumnAlignment(.trailing)
                Text("")
                Text("Balance").gridColumnAlignment(.trailing)
                Text("")
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Divider()
            ForEach(e.rows) { r in
                GridRow {
                    InstitutionPill(r.account.institution)
                    Text(r.account.displayName).lineLimit(1).fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    Text(r.account.owner).fontWeight(.semibold).foregroundStyle(Theme.owner(r.account.owner))
                    Text(Fmt.money(r.priorCents)).foregroundStyle(.secondary).monospacedDigit()
                    Button { e.copyFromLast(r.id) } label: { Image(systemName: "arrow.right") }
                        .buttonStyle(.borderless).disabled(r.priorCents == nil)
                        .help("Copy last month's balance for this account")
                    VStack(alignment: .trailing, spacing: 2) {
                        MoneyField(text: Binding(get: { e.vals[r.id] ?? "" }, set: { e.setValue(r.id, $0) }),
                                   unset: !e.entered.contains(r.id), invalid: e.errors[r.id] != nil,
                                   label: "Balance for \(r.account.displayName)")
                        if let err = e.errors[r.id] { Text(err).font(.caption).foregroundStyle(Theme.bad) }
                    }
                    HStack(spacing: 4) {
                        if let c = e.captured[r.id] {
                            Badge("captured").help("Read from the portal: \(Fmt.money(c.parsedCents))")
                            if c.largeChange { Badge("Large change", warn: true).help("More than 20% different from the previous value") }
                        }
                    }
                }
            }
            Divider()
            GridRow {
                Text("Total").bold(); Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Text(Fmt.money(e.total)).bold().monospacedDigit()
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            }
        }
    }

    private func footer(_ e: EnterSession) -> some View {
        HStack(spacing: 12) {
            Button("\(e.data?.exists == true ? "Replace" : "Save") \(Fmt.monthLabel(e.month))") {
                let m = e.month
                if e.save() { model.showInLedger(m) }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!e.unset.isEmpty || e.rows.isEmpty || !e.busy.isEmpty)
            if !e.unset.isEmpty {
                Text("\(e.unset.count) account\(e.unset.count > 1 ? "s" : "") still need\(e.unset.count > 1 ? "" : "s") a balance. Type 0 for an empty account.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The three portal sign-ins. Open one, sign in yourself, and the balances are read as soon as they show.
struct CaptureCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            Text("Capture from portals").font(.title3.weight(.semibold))
            HStack(alignment: .top, spacing: 12) {
                ForEach(PortalProfile.all) { p in tile(p).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    /// One institution: its name, status and buttons, side by side with the other two.
    private func tile(_ p: PortalProfile) -> some View {
        let portal = model.portal, e = model.enter
        let active = portal.profile == p
        let res = e.results[p.id]
        return VStack(alignment: .leading, spacing: 8) {
            Text(p.label).font(.callout.weight(.semibold))
            status(p, active: active, res: res).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if active {
                    Button(e.busy == "capture:\(p.id)" ? "Reading…" : "Capture Now") { Task { await e.captureNow(p) } }
                        .disabled(!e.busy.isEmpty)
                        .help("Read the balances from the page now, instead of waiting for automatic capture")
                    Button("Close") { portal.stop() }
                } else {
                    Button(res == nil ? "Open Portal" : "Open Again") { e.failure = nil; portal.open(p) }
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
                if let d = portal.detected, d != p.institution { Badge("Looks like \(d.label)", warn: true) }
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
            Text("Not captured").foregroundStyle(.secondary)
        }
    }
}

/// Accounts a portal showed that the ledger doesn't know: register them, or say which existing account they are.
struct NewAccountsCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let e = model.enter
        let pending = PortalProfile.all.flatMap { p in
            (e.results[p.id]?.rows ?? []).filter { !$0.registered && (e.mapTo[$0.key] ?? "").isEmpty }.map { (p, $0) }
        }
        if !pending.isEmpty {
            Card {
                Text("New accounts on the portal").font(.title3.weight(.semibold))
                Text("Add each one to the ledger, or choose the existing account it really is.").font(.callout).foregroundStyle(.secondary)
                ForEach(pending, id: \.1.key) { p, r in row(p, r) }
            }
        }
    }

    private func row(_ p: PortalProfile, _ r: StagingRow) -> some View {
        let e = model.enter
        let form = e.regForm(r)
        let existing = model.accounts.filter { $0.institution == p.institution.label }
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
                ForEach(OWNERS, id: \.self) { Text($0).tag($0) }
            }
            .frame(width: 140)
            Button("Add Account") { e.register(p, r) }.disabled(form.owner.isEmpty)
            Spacer()
            Picker("Or it's", selection: Binding(get: { e.mapTo[r.key] ?? "" }, set: { e.map(p, r, to: $0) })) {
                Text("—").tag("")
                ForEach(existing) { a in Text(a.displayName).tag(a.id) }
            }
            .frame(width: 220)
        }
        .font(.callout)
    }
}

/// A right-aligned money box. Red while unset or invalid; tidies to 12,345.67 when you leave it.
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
