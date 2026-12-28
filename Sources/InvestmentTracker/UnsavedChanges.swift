import AppKit
import InvestmentTrackerCore
import SwiftUI

// One guard for every page with a Save button. Leaving such a page with unsaved edits (another page, another month on
// Enter balances, closing the window, quitting) first asks Save / Discard Changes / Cancel. Views only change pages
// through `AppModel.section`, which goes through here; pure view state (dashboard tabs, filters, the ledger month)
// never asks. A half-entered month on Enter balances can also be kept for later, as its amounts are on disk.
// To add a page: say how to tell, save and discard its edits in the three switches below.

private enum LeaveChoice: String {
    case save = "Save", keep = "Keep for Later", discard = "Discard Changes", cancel = "Cancel"
}

extension AppModel {
    /// True when `page` has edits that Save would write.
    func hasUnsavedEdits(_ page: SidebarItem) -> Bool {
        switch page {
        case .enter: enter.hasUnsavedChanges
        case .settings: settingsDirty
        case .ledger: hasUnsavedLedgerEdits
        case .dashboard, .accounts, .backup: false
        }
    }

    var pagesWithUnsavedEdits: [SidebarItem] { SidebarItem.allCases.filter(hasUnsavedEdits) }

    /// True when leaving `page` needs an answer: it has edits the user hasn't already chosen to keep for later.
    private func needsAnswer(_ page: SidebarItem) -> Bool {
        hasUnsavedEdits(page) && !(page == .enter && enter.isSetAsideForLater)
    }

    var pagesToAskAbout: [SidebarItem] { SidebarItem.allCases.filter(needsAnswer) }

    /// Why `page` can't be saved as it stands, or nil if Save can be tried.
    private func saveBlocker(_ page: SidebarItem) -> String? {
        switch page {
        case .enter: enter.saveBlocker
        case .settings: settingsDraft?.problems.first
        case .ledger: ledgerSaveBlocker
        default: nil
        }
    }

    /// Saves `page`. Returns false if that failed; the problem is then shown on the page or in the error alert.
    private func saveEdits(_ page: SidebarItem) -> Bool {
        switch page {
        case .enter: return enter.save() != nil
        case .settings:
            if let error = saveSettings() { errorMessage = error; return false }
            return true
        case .ledger: return saveLedgerDrafts()
        default: return true
        }
    }

    private func discardEdits(_ page: SidebarItem) {
        switch page {
        case .enter: enter.discard()
        case .settings: settingsDraft = nil
        case .ledger: ledgerDrafts = [:]
        default: break
        }
    }

    /// Before leaving `pages`, asks about each one with unsaved edits in turn. Calls `done(true)` once every one is
    /// saved or discarded, or `done(false)` if the user cancelled or a save failed (the failed page is then shown).
    func confirmLeaving(_ pages: [SidebarItem], done: @escaping (Bool) -> Void) {
        guard let i = pages.firstIndex(where: needsAnswer) else { done(true); return }
        guard !confirmingLeave else { done(false); return }
        let page = pages[i], rest = Array(pages[(i + 1)...])
        let blocker = saveBlocker(page)

        let alert = NSAlert()
        alert.messageText = switch page {
        case .enter: "Save the balances you entered for \(Fmt.monthLabel(enter.month))?"
        case .ledger: "Save your Ledger changes for \(ledgerDrafts.keys.sorted().map(Fmt.monthLabel).joined(separator: ", "))?"
        default: "Save your changes to \(page.rawValue)?"
        }
        // A month that can't be saved yet would otherwise have to be thrown away in order to leave.
        let canKeep = page == .enter && blocker != nil && enter.isKeptOnDisk
        alert.informativeText = blocker.map {
            canKeep ? "\($0) Keep what you've entered for later, discard it, or cancel to keep editing."
                : "\($0) Discard the changes, or cancel to keep editing."
        } ?? "Your changes will be lost if you don't save them."
        let choices: [LeaveChoice] = blocker == nil ? [.save, .discard, .cancel]
            : canKeep ? [.keep, .discard, .cancel] : [.discard, .cancel]
        for c in choices {
            let button = alert.addButton(withTitle: c.rawValue)
            button.hasDestructiveAction = c == .discard && blocker != nil
        }

        let respond = { [self] (r: NSApplication.ModalResponse) in
            confirmingLeave = false
            let i = r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            // Every answer but Cancel leaves the box being edited first: closing it afterwards would put its amount
            // back as unsaved.
            switch choices.indices.contains(i) ? choices[i] : .cancel {
            case .save:
                window?.makeFirstResponder(nil)
                guard saveEdits(page) else { shownSection = page; done(false); return }
            case .keep:
                window?.makeFirstResponder(nil)
                enter.keepForLater()
            case .discard:
                window?.makeFirstResponder(nil)
                discardEdits(page)
            case .cancel:
                done(false); return
            }
            confirmLeaving(rest, done: done)
        }
        confirmingLeave = true
        if let w = window, w.isVisible, w.attachedSheet == nil {
            alert.beginSheetModal(for: w, completionHandler: respond)
        } else {
            respond(alert.runModal())
        }
    }
}

/// Asks before the main window closes with unsaved edits. SwiftUI owns the window's delegate, so this stands in
/// front of it: it answers windowShouldClose and passes every other delegate message on.
struct WindowCloseGuard: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> GuardView { GuardView(model: model) }
    func updateNSView(_ view: GuardView, context: Context) { view.install() }

    final class GuardView: NSView {
        let model: AppModel
        private var proxy: Proxy?

        init(model: AppModel) { self.model = model; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
        }

        /// Puts the proxy in front of the window's delegate (again, if SwiftUI replaced it).
        func install() {
            guard let window else { return }
            model.window = window
            if let proxy, window.delegate === proxy { return }
            let p = Proxy(model: model, inner: window.delegate)
            proxy = p
            window.delegate = p
        }
    }

    final class Proxy: NSObject, NSWindowDelegate {
        let model: AppModel
        weak var inner: NSWindowDelegate?

        init(model: AppModel, inner: NSWindowDelegate?) { self.model = model; self.inner = inner }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || (inner?.responds(to: selector) ?? false)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            inner?.responds(to: selector) == true ? inner : nil
        }

        @MainActor
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard model.commitFields() else { return false }
            let pages = model.pagesToAskAbout
            guard !pages.isEmpty else { return inner?.windowShouldClose?(sender) ?? true }
            model.confirmLeaving(pages) { ok in if ok { sender.performClose(nil) } }
            return false
        }
    }
}

// The Ledger table's edits (#7), held per month in `ledgerDrafts` until saved.
extension AppModel {
    /// Holds what was typed into a cell of the Ledger's month.
    func editLedger(_ r: MonthRow, _ text: String) {
        let saved = r.balanceCents.map { Fmt.money($0) } ?? ""
        var d = ledgerDrafts[ledgerMonth] ?? [:]
        // Back to the recorded amount (or still empty) is no edit.
        if text == saved || Fmt.tidyMoneyInput(text) == saved { d[r.id] = nil } else { d[r.id] = text }
        ledgerDrafts[ledgerMonth] = d.isEmpty ? nil : d
        if d[r.id] != nil { saveNotice = nil }
    }

    /// Each edited month's save plan, oldest first.
    private func ledgerPlans() -> [(month: String, plan: LedgerEditPlan)] {
        ledgerDrafts.keys.sorted().compactMap { m in
            month(m).map { (m, planLedgerEdits(rows: $0.rows, drafts: ledgerDrafts[m] ?? [:])) }
        }
    }

    var ledgerSaveBlocker: String? {
        guard let bad = ledgerPlans().first(where: { !$0.plan.invalid.isEmpty }) else { return nil }
        if !bad.plan.negative.isEmpty { return Fmt.negativeBalanceMessage }
        return "\(Fmt.monthLabel(bad.month)) has a balance that isn't an amount (type 0 for an empty account)."
    }

    /// Saves every edited month. Months saved before a failure stay saved and lose their drafts.
    func saveLedgerDrafts() -> Bool {
        for (m, plan) in ledgerPlans() {
            guard plan.invalid.isEmpty else { shownSection = .ledger; ledgerMonth = m; return false }
            guard change({ try $0.saveLedgerEdits(m, plan.changes) }) else { ledgerMonth = m; return false }
            ledgerDrafts[m] = nil
        }
        return true
    }
}
