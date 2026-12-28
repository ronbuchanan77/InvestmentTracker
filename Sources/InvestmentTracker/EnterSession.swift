import Foundation
import InvestmentTrackerCore
import Observation

/// The Enter balances page's working state. Lives on AppModel so typing and captures survive switching pages,
/// and so an automatic capture lands even if the page isn't showing. Nothing is saved until save();
/// unsaved amounts are also kept on disk, month by month, so quitting doesn't lose them.
@MainActor @Observable
final class EnterSession {
    struct LastCapture { let payload: PagePayload; let parsed: ParseResult }
    struct Failure { let text: String; var debugFile: URL? }

    @ObservationIgnored weak var model: AppModel?

    private(set) var month = Fmt.currentMonth()
    /// The month's boxes, captures and rules. nil until the page is first shown.
    private(set) var page: EnterMonth?
    private(set) var results: [String: Staging] = [:]      // profile id → latest staging
    private(set) var lastCaptures: [String: LastCapture] = [:]
    private(set) var latest: LastCapture?                  // most recent capture of any profile (for diagnostics)
    var failure: Failure?
    var busy = ""
    var reg: [String: (name: String, owner: String)] = [:] // staging key → registration form

    /// Where unsaved amounts are kept. Set when the ledger opens.
    @ObservationIgnored var store: DraftStore?
    /// True when the file holds what the page holds, so leaving loses nothing.
    private(set) var isKeptOnDisk = false
    /// True when the page was filled from amounts kept earlier.
    private var wasRestored = false
    var showsRestoredNotice: Bool { wasRestored && hasUnsavedChanges }
    /// What was last kept for later, or restored from disk, by month; leaving with just that asks nothing.
    private var keptForLater: [String: MonthDraft] = [:]
    var isSetAsideForLater: Bool { isKeptOnDisk && keptForLater[month] == page?.unsaved }
    /// True when any month has amounts kept on disk.
    var hasKeptDrafts: Bool { store?.isEmpty == false }

    var rows: [MonthRow] { page?.rows ?? [] }
    var unset: [MonthRow] { page?.unfilled ?? [] }

    /// True while the page holds an amount that isn't in the ledger.
    var hasUnsavedChanges: Bool { page?.isDirty ?? false }

    /// Why Save is unavailable right now, or nil if it can be tried.
    var saveBlocker: String? { busy.isEmpty ? page?.saveBlocker : "A capture is still being read." }
    var canSave: Bool { busy.isEmpty && page?.canSave == true }

    /// Shows a month as it is recorded, with any amounts kept for it, and drops this session's captures.
    /// Future months are never entered: asking for one lands on the current month.
    func load(_ requested: String) {
        let m = min(requested, Fmt.currentMonth())
        month = m
        page = model?.month(m).map(EnterMonth.init)
        results = [:]; reg = [:]
        let kept = store?.draft(for: m)
        if let kept { page?.restore(kept) }
        wasRestored = kept != nil
        if kept != nil { keptForLater[m] = page?.unsaved }
        keep()
    }

    /// Back to the recorded balances: what was typed or captured for this month is dropped, here and on disk.
    func discard() {
        forget(month)
        load(month)
    }

    /// Drops every month's unsaved amounts, when the ledger they were typed against is replaced.
    func discardAll() {
        do { try store?.removeAll() } catch { model?.errorMessage = error.localizedDescription }
        page = nil; wasRestored = false; keptForLater = [:]
    }

    func keepForLater() { keptForLater[month] = page?.unsaved }

    private func forget(_ m: String) {
        do { try store?.keep(nil, for: m) } catch { model?.errorMessage = error.localizedDescription }
    }

    /// Writes the page's unsaved amounts to disk. If that fails, leaving the page asks as if nothing were kept.
    private func keep() {
        guard let store, let page else { isKeptOnDisk = false; return }
        if page.unsaved == nil { wasRestored = false } // nothing restored is left to speak of
        isKeptOnDisk = (try? store.keep(page.unsaved, for: page.month)) != nil
    }

    func loadIfNeeded() { if page == nil { load(month) } }

    /// Catches up with the ledger after any change to it, keeping unsaved amounts and captures.
    func refresh() {
        guard page != nil, let now = model?.month(month) else { return }
        page?.rebase(on: now)
        keep()
    }

    func setValue(_ id: String, _ v: String) { page?.type(id, v); keep() }

    /// Copies one account's last-month balance into this month.
    func copyFromLast(_ id: String) {
        guard let p = rows.first(where: { $0.id == id })?.priorCents else { return }
        setValue(id, Fmt.money(p))
    }

    // ----- captures -----

    /// Stages a parsed capture against this month and puts its balances into the table.
    func receive(_ profile: PortalProfile, _ payload: PagePayload, _ parsed: ParseResult) {
        let c = LastCapture(payload: payload, parsed: parsed)
        lastCaptures[profile.id] = c
        latest = c
        loadIfNeeded()
        stage(profile)
    }

    /// `again` stages a page already in the table, once an account it showed has been added or linked.
    private func stage(_ profile: PortalProfile, again: Bool = false) {
        guard let c = lastCaptures[profile.id],
              let st = model?.attempt({ try $0.evaluate(month, c.parsed, institutionId: profile.institutionId, owner: profile.owner) }) else { return }
        page?.capture(st, profile: profile.id, keepingTyped: again)
        keep()
        results[profile.id] = st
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

    /// Registers an account the portal showed that the ledger didn't know, then stages that capture again.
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
        stage(profile, again: true)
        failure = nil
    }

    /// Says an unrecognized captured account is really this existing one, and remembers it: the account's match
    /// text becomes what the reader identified it by.
    func map(_ profile: PortalProfile, _ r: StagingRow, to accountId: String) {
        guard !accountId.isEmpty, let s = r.suggest, let model else { return }
        guard model.change({ try $0.updateAccount(accountId, AccountPatch(matchText: s.matchText)) }) else { return }
        stage(profile, again: true)
    }

    // ----- save -----

    struct Saved { let month: String; let isFirst: Bool; let changed: Int }

    /// Saves what differs from the ledger, typed and captured together. Returns what was saved, or nil if it failed.
    func save() -> Saved? {
        guard let model, let page, page.canSave else { return nil }
        let m = month, new = page.entries
        var changed = 0
        switch model.attemptChange({ changed = try $0.saveMonth(m, manual: new.typed, captured: new.captured).saved }) {
        case .done: break
        case .notWritten(let error):
            model.errorMessage = "\(Fmt.monthLabel(m)) wasn't saved. Your amounts are still on this page, so you can try again.\n\(error.localizedDescription)"
            return nil
        case .writtenNotReloaded(let error): model.errorMessage = error.localizedDescription // but it is saved
        }
        model.portal.stop()
        forget(m)
        load(m) // shows the saved amounts; the captures are done with
        return Saved(month: m, isFirst: !page.isSaved, changed: changed)
    }
}
