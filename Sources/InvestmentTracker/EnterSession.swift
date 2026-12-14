import Foundation
import InvestmentTrackerCore
import Observation

/// The Enter balances page's working state. Lives on AppModel so typing and captures survive switching pages,
/// and so an automatic capture lands even if the page isn't showing. Nothing is saved until save().
@MainActor @Observable
final class EnterSession {
    struct Captured: Equatable { let key: String; let parsedCents: Int64; let profile: String; let largeChange: Bool }
    struct LastCapture { let payload: PagePayload; let parsed: ParseResult }
    struct Failure { let text: String; var debugFile: URL? }

    @ObservationIgnored weak var model: AppModel?

    private(set) var month = Fmt.currentMonth()
    private(set) var data: MonthData?
    var vals: [String: String] = [:]
    var entered: Set<String> = []
    var errors: [String: String] = [:]
    private(set) var captured: [String: Captured] = [:]   // accountId → what the portal showed
    private(set) var results: [String: Staging] = [:]      // profile id → latest staging
    private(set) var lastCaptures: [String: LastCapture] = [:]
    private(set) var latest: LastCapture?                  // most recent capture of any profile (for diagnostics)
    var failure: Failure?
    var busy = ""
    var reg: [String: (name: String, owner: String)] = [:] // staging key → registration form

    var rows: [MonthRow] { data?.rows.filter { $0.account.active } ?? [] }
    var unset: [MonthRow] { rows.filter { !entered.contains($0.id) } }
    var total: Int64 { rows.reduce(0) { $0 + (Fmt.parseCents(vals[$1.id] ?? "") ?? 0) } }

    /// True once a balance has been typed, copied or captured for this month and not yet saved.
    var hasUnsavedChanges: Bool { !entered.isEmpty }

    /// Why Save is unavailable right now, or nil if it can be tried.
    var saveBlocker: String? {
        if !busy.isEmpty { return "A capture is still being read." }
        if !unset.isEmpty {
            return "\(unset.count) account\(unset.count > 1 ? "s" : "") still need\(unset.count > 1 ? "" : "s") a balance, so \(Fmt.monthLabel(month)) can't be saved yet."
        }
        return nil
    }

    /// Switches month. Every month starts from a clean slate: $0.00 in red until captured, typed or filled.
    /// Future months are never entered: asking for one lands on the current month.
    func load(_ requested: String) {
        let m = min(requested, Fmt.currentMonth())
        month = m
        data = model?.month(m)
        vals = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Fmt.money(0)) })
        entered = []; errors = [:]; captured = [:]; results = [:]; reg = [:]
    }

    func loadIfNeeded() { if data == nil { load(month) } }

    func setValue(_ id: String, _ v: String) { vals[id] = v; entered.insert(id); errors[id] = nil }

    /// Copies one account's last-month balance into this month.
    func copyFromLast(_ id: String) {
        guard let p = rows.first(where: { $0.id == id })?.priorCents else { return }
        vals[id] = Fmt.money(p); entered.insert(id); errors[id] = nil
    }

    // ----- captures -----

    /// Stages a parsed capture against this month and puts its balances into the table.
    func receive(_ profile: PortalProfile, _ payload: PagePayload, _ parsed: ParseResult) {
        let c = LastCapture(payload: payload, parsed: parsed)
        lastCaptures[profile.id] = c
        latest = c
        restage(profile)
    }

    func restage(_ profile: PortalProfile) {
        guard let c = lastCaptures[profile.id],
              let st = model?.attempt({ try $0.evaluate(month, c.parsed, institutionId: profile.institutionId, owner: profile.owner) }) else { return }
        apply(profile.id, st)
    }

    private func apply(_ profileId: String, _ st: Staging) {
        let known = st.rows.filter { $0.accountId != nil }
        for r in known { vals[r.accountId!] = Fmt.money(r.parsedCents); entered.insert(r.accountId!); errors[r.accountId!] = nil }
        captured = captured.filter { $0.value.profile != profileId }
        for r in known {
            captured[r.accountId!] = Captured(key: r.key, parsedCents: r.parsedCents, profile: profileId, largeChange: r.flags.contains("large-change"))
        }
        results[profileId] = st
    }

    /// Manual "Capture now": reads the open portal page, parses it, and stages the result.
    func captureNow(_ profile: PortalProfile) async {
        guard let model else { return }
        busy = "capture:\(profile.id)"; failure = nil
        defer { busy = "" }
        do {
            let payload = try await model.portal.captureNow()
            let parsed = model.parse(profile, payload)
            latest = LastCapture(payload: payload, parsed: parsed)
            if parsed.rows.isEmpty {
                let debug = await model.portal.saveDebugSnapshot()
                let hint = profile.reader == .generic
                    ? "None of \(profile.institutionName)'s accounts were found on this page by their \"Find on portal page\" text. Open the page that lists your balances and try again, check that text on the Accounts page, or enter the balances manually."
                    : "Nothing that looks like \(profile.reader.label) balances was found on this page. Open the accounts page and try again, or enter the balances manually."
                failure = Failure(text: hint, debugFile: debug)
                return
            }
            receive(profile, payload, parsed)
        } catch let e as CaptureFailure {
            failure = Failure(text: e.message, debugFile: e.debugFile)
        } catch {
            failure = Failure(text: error.localizedDescription)
        }
    }

    /// The name and owner offered for a new account: the owner the page named, else the sign-in's owner, else the
    /// only owner there is.
    func regForm(_ r: StagingRow, _ profile: PortalProfile) -> (name: String, owner: String) {
        if let f = reg[r.key] { return f }
        let owners = model?.owners.map(\.name) ?? []
        let owner = [r.suggest?.owner, profile.owner, owners.count == 1 ? owners[0] : nil]
            .compactMap { $0 }.first { owners.contains($0) } ?? ""
        return (r.suggest?.name ?? r.name, owner)
    }

    /// Registers an account the portal showed that the ledger didn't know, then re-stages that capture.
    /// What the reader identified it by becomes the account's match text, so the next capture knows it.
    func register(_ profile: PortalProfile, _ r: StagingRow) {
        guard let s = r.suggest, let model else { return }
        let f = regForm(r, profile)
        guard let owner = model.owners.first(where: { $0.name == f.owner }) else {
            failure = Failure(text: "Choose an owner before adding the account."); return
        }
        let a = NewAccount(institutionId: s.institutionId, ownerId: owner.id, name: f.name, matchText: s.matchText,
                           taxBucket: s.taxBucket)
        guard model.change({ try $0.createAccount(a) }) else { return }
        refreshRows()
        restage(profile)
        failure = nil
    }

    /// Says an unrecognized captured account is really this existing one, and remembers it: the account's match
    /// text becomes what the reader identified it by.
    func map(_ profile: PortalProfile, _ r: StagingRow, to accountId: String) {
        guard !accountId.isEmpty, let s = r.suggest, let model else { return }
        guard model.change({ try $0.updateAccount(accountId, AccountPatch(matchText: s.matchText)) }) else { return }
        refreshRows()
        restage(profile)
    }

    /// Re-reads the month after accounts changed, keeping what was typed; new rows start unset.
    private func refreshRows() {
        guard let model else { return }
        data = model.month(month)
        for row in rows where vals[row.id] == nil { vals[row.id] = Fmt.money(0) }
    }

    // ----- save -----

    /// Saves typed and captured balances together. Returns true on success.
    func save() -> Bool {
        guard let model else { return false }
        var manual: [BalanceEntry] = [], caps: [CapturedEntry] = [], errs: [String: String] = [:]
        for r in rows where entered.contains(r.id) {
            guard let cents = Fmt.parseCents(vals[r.id] ?? "") else { errs[r.id] = "Enter a number like 12,345.67 (no negatives)."; continue }
            if let c = captured[r.id] { caps.append(CapturedEntry(accountId: r.id, parsedCents: c.parsedCents, cents: cents)) }
            else { manual.append(BalanceEntry(accountId: r.id, cents: cents)) }
        }
        errors = errs
        guard errs.isEmpty, !(manual.isEmpty && caps.isEmpty) else { return false }
        let m = month
        guard model.change({ try $0.saveMonth(m, manual: manual, captured: caps) }) else { return false }
        model.portal.stop()
        load(m) // fresh slate; the saved values now show as "Saved before"
        return true
    }
}
