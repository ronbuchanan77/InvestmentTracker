// In-app portal browser: replaces the web app's Playwright + Chrome session.
// The USER types the password and completes MFA. The only thing this code types is the profile's access ID
// (a username) into an empty sign-in box. It never reads, types or stores passwords, codes, cookies or tokens:
// the web view uses a non-persistent data store that is discarded when the window closes.
import AppKit
import InvestmentTrackerCore
import Observation
import SwiftUI
import WebKit

/// One portal tile on Enter balances: an institution's portal, opened with one of its sign-ins (or with none, when
/// the institution has a portal address but no sign-ins).
struct PortalProfile: Identifiable, Hashable {
    let id: String
    let institutionId: Int64
    let institutionName: String
    let label: String
    let owner: String?
    let accessId: String
    let url: URL
    let reader: PortalReader

    /// Every institution with a portal address gives one tile per sign-in, or one tile if it has none. A sign-in
    /// is labelled by its owner, or by its position when several have none.
    static func all(_ institutions: [Institution]) -> [PortalProfile] {
        institutions.flatMap { inst -> [PortalProfile] in
            guard let s = inst.portalURL, let url = URL(string: s) else { return [] }
            let reader = PortalReader.forURL(s)
            if inst.signIns.isEmpty {
                return [PortalProfile(id: "inst-\(inst.id)", institutionId: inst.id, institutionName: inst.name, label: inst.name,
                                      owner: nil, accessId: "", url: url, reader: reader)]
            }
            return inst.signIns.enumerated().map { n, si in
                let suffix = si.ownerName ?? (inst.signIns.count > 1 ? "Sign-in \(n + 1)" : nil)
                return PortalProfile(id: "signin-\(si.id)", institutionId: inst.id, institutionName: inst.name,
                                     label: suffix.map { "\(inst.name) · \($0)" } ?? inst.name,
                                     owner: si.ownerName, accessId: si.loginId ?? "", url: url, reader: reader)
            }
        }
    }
}

struct CaptureFailure: Error, LocalizedError {
    let message: String
    var debugFile: URL? = nil
    var errorDescription: String? { message }
}

@MainActor @Observable
final class Portal: NSObject {
    enum State: Equatable { case idle, awaitingLogin, signedIn }

    private(set) var profile: PortalProfile?
    private(set) var state: State = .idle
    /// The tuned reader the open page looks like it belongs to, if any.
    private(set) var detected: PortalReader?
    private(set) var log: [String] = []

    // What the window's bar and failure message show.
    struct Failure: Equatable {
        let url: URL
        /// The page never arrived, so whatever was showing before it is still there.
        let beforeLoading: Bool
    }
    private(set) var host = ""
    private(set) var security = PortalPage.Security.unknown
    private(set) var isLoading = false
    private(set) var failure: Failure?
    private(set) var backAction = PortalPage.Back.none

    /// Parses a payload for an institution (set by AppModel, which knows the capture settings).
    @ObservationIgnored var parse: ((PortalProfile, PagePayload) -> ParseResult)?
    /// Called when the watcher has seen the same balances twice in a row. The window closes afterwards.
    @ObservationIgnored var onStable: ((PortalProfile, PagePayload, ParseResult) -> Void)?
    /// "Edit Address" on the failure message, with the institution's ID. The portal window is already closed.
    @ObservationIgnored var onEditAddress: ((Int64) -> Void)?
    /// Demo mode: the made-up portal pages (DemoPortal), served in place of the demo's `.example` addresses.
    @ObservationIgnored var demoPage: (@MainActor (URL) -> String)?
    /// How often the watcher reads the page. The recorded demo tour shortens it.
    @ObservationIgnored var watchInterval: Duration = .milliseconds(1500)
    /// Where the portal window opens; nil centers it. The recorded demo tour puts it over the main window.
    @ObservationIgnored var windowFrame: NSRect?
    /// Makes the portal window. Tests give one that stays out of sight.
    @ObservationIgnored var makeWindow: (NSRect, NSWindow.StyleMask) -> NSWindow = {
        NSWindow(contentRect: $0, styleMask: $1, backing: .buffered, defer: false)
    }

    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var webView: WKWebView?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var frames: [String: (payload: PagePayload, isMain: Bool, at: Date)] = [:]
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var session = UUID()

    func note(_ msg: String) {
        log.append("\(isoNow()) \(msg)")
        if log.count > 200 { log.removeFirst() }
    }

    // ----- session -----

    func open(_ p: PortalProfile) {
        stop()
        session = UUID()
        profile = p
        state = .awaitingLogin
        frames = [:]

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // in memory only: nothing persisted to disk
        config.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15" // present as Safari, which the portals support
        let world = WKContentWorld.world(name: "ledger-reader") // isolated from the portal's own scripts
        let ucc = config.userContentController
        ucc.add(WeakHandler(self), contentWorld: world, name: "ledger")
        ucc.addUserScript(WKUserScript(source: Self.readerScript(accessId: p.accessId), injectionTime: .atDocumentEnd,
                                       forMainFrameOnly: false, in: world))

        var url = p.url
        if DemoPortal.handles(url), let demoPage {
            config.setURLSchemeHandler(DemoPortalSchemeHandler(page: demoPage), forURLScheme: DemoPortal.scheme)
            url = DemoPortal.local(url)
        }

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        let changed: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.updateState() } }
        observations = [
            wv.observe(\.url) { _, _ in changed() },
            wv.observe(\.isLoading) { _, _ in changed() },
            wv.observe(\.canGoBack) { _, _ in changed() },
            wv.observe(\.hasOnlySecureContent) { _, _ in changed() },
        ]
        webView = wv

        let w = makeWindow(NSRect(x: 0, y: 0, width: 1150, height: 820), [.titled, .closable, .resizable, .miniaturizable])
        w.title = "\(p.label) — sign in here; balances are read automatically"
        w.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: PortalWindowView(portal: self, webView: wv))
        content.sizingOptions = [] // the window keeps its own size
        w.contentView = content
        w.delegate = self
        if let windowFrame { w.setFrame(windowFrame, display: false) } else { w.center() }
        w.makeKeyAndOrderFront(nil)
        window = w

        note("opening \(p.url.host() ?? "portal")")
        wv.load(URLRequest(url: url))
        updateBar()
        startWatcher()
    }

    /// The open portal page, for the recorded demo tour to type into.
    var demoWebView: WKWebView? { webView }

    /// Closes the window and forgets everything read from it.
    func stop() {
        watchTask?.cancel(); watchTask = nil
        observations = []
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.stopLoading()
        webView = nil
        if let w = window { window = nil; w.delegate = nil; w.close() }
        if profile != nil { note("session stopped") }
        profile = nil
        state = .idle
        detected = nil
        frames = [:]
        host = ""
        security = .unknown
        isLoading = false
        failure = nil
        backAction = .none
    }

    // ----- the window's bar -----

    /// Back to the previous page; from a link that didn't load, back to the page it was on.
    func goBack() {
        switch backAction {
        case .history: failure = nil; webView?.goBack()
        case .hideFailure: failure = nil; updateBar()
        case .none: break
        }
    }

    /// Reload, and "Try Again" on the failure message. A page that failed has to be asked for by its address.
    func reload() {
        guard let webView else { return }
        if let failed = failure { failure = nil; webView.load(URLRequest(url: failed.url)) } else { webView.reload() }
    }

    func editAddress() {
        guard let id = profile?.institutionId else { return }
        stop()
        onEditAddress?(id)
    }

    private func updateBar() {
        guard let webView else { return }
        var url = failure?.url ?? webView.url ?? profile?.url
        // Demo mode's pages are stand-ins for https addresses.
        var secureContent = webView.hasOnlySecureContent
        if url?.scheme == DemoPortal.scheme, var c = url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) {
            c.scheme = "https"; url = c.url; secureContent = true
        }
        host = PortalPage.host(url)
        security = failure == nil ? PortalPage.security(url, onlySecureContent: secureContent) : .unknown
        isLoading = webView.isLoading
        backAction = PortalPage.back(failedBeforeLoading: failure?.beforeLoading ?? false,
                                     hasPage: webView.backForwardList.currentItem != nil, canGoBack: webView.canGoBack)
    }

    private func failed(_ error: Error, beforeLoading: Bool) {
        note("navigation: \(error.localizedDescription)")
        guard PortalPage.isFailure(error), let url = PortalPage.failedURL(error) ?? webView?.url ?? profile?.url else { return }
        failure = Failure(url: url, beforeLoading: beforeLoading)
        updateBar()
    }

    private func updateState() {
        updateBar()
        guard let url = webView?.url?.absoluteString else { return }
        detected = detectReader(url)
        let onLogin = url == "about:blank" || url.range(of: "sign-?in|log-?in|auth|mfa|verify", options: [.regularExpression, .caseInsensitive]) != nil
        let new: State = onLogin ? .awaitingLogin : .signedIn
        if new != state { state = new; note(new == .signedIn ? "signed in (\(Self.safeURL(url)))" : "on sign-in page") }
    }

    /// Drops query strings and fragments, which may hold tokens.
    static func safeURL(_ u: String) -> String {
        guard var c = URLComponents(string: u), c.scheme == "https" || c.scheme == "http" else { return u }
        c.query = nil; c.fragment = nil
        return c.string ?? u
    }

    // ----- reading the page -----

    /// The page as of the last reports from its frames (main frame first). nil when no window is open.
    func currentPayload() -> PagePayload? {
        guard webView != nil else { return nil }
        let fresh = frames.values.filter { Date().timeIntervalSince($0.at) < 6 }.sorted { $0.isMain && !$1.isMain }
        let main = fresh.first?.payload
        return PagePayload(url: Self.safeURL(main?.url ?? webView?.url?.absoluteString ?? ""), title: main?.title ?? "",
                           text: fresh.map(\.payload.text).joined(separator: "\n"), rows: fresh.flatMap(\.payload.rows))
    }

    private static func hasAmount(_ p: PagePayload) -> Bool {
        p.text.range(of: #"\$\s?\d[\d,]*\.\d{2}"#, options: .regularExpression) != nil
    }

    /// Manual capture: waits up to 15 s for balances to render, then returns the page.
    func captureNow() async throws -> PagePayload {
        guard webView != nil else { throw CaptureFailure(message: "The portal window is closed. Open the portal again.") }
        note("waiting for balances to render")
        let s = session
        for _ in 0..<30 {
            if let p = currentPayload(), Self.hasAmount(p) {
                try? await Task.sleep(for: .milliseconds(400)) // let late renders settle
                guard s == session, let settled = currentPayload() else { break }
                note("read \(settled.rows.count) rows")
                return settled
            }
            try? await Task.sleep(for: .milliseconds(500))
            if s != session { break }
        }
        let debug = await saveDebugSnapshot()
        note("timed out waiting for balances")
        throw CaptureFailure(message: "No balances appeared on the page. Open the page that lists your accounts and balances, then capture again.",
                             debugFile: debug)
    }

    /// Auto-capture: once signed in, read the page every 1.5 s (read-only) until it shows balances the parser
    /// understands, and the same balances twice in a row (so a half-rendered page isn't taken). Nothing is saved:
    /// the user still reviews and clicks Save.
    private func startWatcher() {
        let s = session
        watchTask = Task { [weak self] in
            var lastSig: String?
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.watchInterval ?? .milliseconds(1500))
                guard let self, s == self.session, let p = self.profile else { return }
                guard self.state == .signedIn, let payload = self.currentPayload(), Self.hasAmount(payload),
                      let parsed = self.parse?(p, payload), !parsed.rows.isEmpty,
                      parsed.notFound == 0 else { lastSig = nil; continue } // generic: wait until every account shows
                let sig = parsed.rows.map { "\($0.key)=\($0.cents)" }.joined(separator: ",")
                if sig == lastSig {
                    self.note("balances found automatically (\(parsed.rows.count) accounts); staged for review")
                    self.onStable?(p, payload, parsed)
                    self.stop() // done with the portal: close the window
                    return
                }
                lastSig = sig
            }
        }
    }

    /// Saves a local web archive of the page (all frames) for diagnosing a parser failure. Stays on this Mac.
    func saveDebugSnapshot() async -> URL? {
        guard let wv = webView else { return nil }
        let dir = LedgerLocation.appSupportDir.appendingPathComponent("debug", isDirectory: true)
        let data: Data? = await withCheckedContinuation { cont in wv.createWebArchiveData { cont.resume(returning: try? $0.get()) } }
        guard let data else { return nil }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent("capture-\(Backup.stampFull()).webarchive")
            try data.write(to: file)
            note("debug snapshot saved: \(file.lastPathComponent)")
            return file
        } catch { return nil }
    }

    fileprivate func receive(_ body: Any) {
        guard let m = body as? [String: Any], let kind = m["kind"] as? String else { return }
        switch kind {
        case "page":
            guard let id = m["frameId"] as? String else { return }
            let rows = (m["rows"] as? [[Any]] ?? []).map { $0.map { "\($0)" } }
            frames[id] = (PagePayload(url: m["url"] as? String ?? "", title: m["title"] as? String ?? "",
                                      text: m["text"] as? String ?? "", rows: rows),
                          m["isMain"] as? Bool ?? false, Date())
        case "note":
            if let t = m["text"] as? String { note(t) }
        default: break
        }
    }

    // Runs in every frame, in an isolated script world. Reports table rows and visible text every 1.5 s,
    // and fills the access ID into an empty, visible username box (never a password box; never submits).
    private static func readerScript(accessId: String) -> String {
        let id = (try? String(data: JSONEncoder().encode(accessId), encoding: .utf8)) ?? "null"
        return """
        (() => {
          if (window.__ledgerReader) return; window.__ledgerReader = true;
          const ACCESS_ID = \(id);
          const frameId = Math.random().toString(36).slice(2);
          const isMain = window.top === window;
          const send = (m) => { try { window.webkit.messageHandlers.ledger.postMessage(m); } catch (e) {} };
          const clean = (s) => String(s ?? '').replace(/\\s+/g, ' ').trim();
          const read = () => {
            const rows = [];
            document.querySelectorAll('tr, [role="row"]').forEach((tr) => {
              const cells = [...tr.querySelectorAll('th, td, [role="cell"], [role="gridcell"], [role="columnheader"], [role="rowheader"]')]
                .map((c) => clean(c.innerText));
              if (cells.some(Boolean)) rows.push(cells);
            });
            send({ kind: 'page', frameId, isMain, url: location.href, title: document.title, rows,
                   text: document.body ? document.body.innerText : '' });
          };
          read(); setInterval(read, 1500);

          if (!ACCESS_ID) return;
          const FIELD = ['input[type="text"]', 'input[type="email"]', 'input[type="tel"]', 'input[type="number"]', 'input:not([type])']
            .map((s) => s + ':not([readonly]):not([disabled])').join(', ');
          const HINT = /user|login|access|client|sign.?in|card|\\bid\\b|identifier|email/i;
          const visible = (el) => { const r = el.getBoundingClientRect(); const s = getComputedStyle(el);
            return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
          const started = Date.now();
          const timer = setInterval(() => {
            if (Date.now() - started > 45000) { clearInterval(timer); return; }
            const cands = [...document.querySelectorAll(FIELD)].filter(visible).map((el) => ({ el, empty: !el.value,
              hint: [el.name, el.id, el.autocomplete, el.placeholder, el.getAttribute('aria-label'), el.labels && el.labels[0] && el.labels[0].innerText].join(' ') }))
              .filter((c) => !/search/i.test(c.hint));
            const pick = cands.find((c) => HINT.test(c.hint)) || (cands.length === 1 ? cands[0] : null);
            if (!pick) return;
            clearInterval(timer);
            if (!pick.empty) { send({ kind: 'note', text: 'sign-in box already had text; left it alone' }); return; }
            const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
            setter.call(pick.el, ACCESS_ID);
            pick.el.dispatchEvent(new Event('input', { bubbles: true }));
            pick.el.dispatchEvent(new Event('change', { bubbles: true }));
            send({ kind: 'note', text: 'pre-filled the access ID on the sign-in page' });
          }, 750);
        })();
        """
    }
}

extension Portal: WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        MainActor.assumeIsolated { failure = nil; updateBar() }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { updateState() }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { failed(error, beforeLoading: false) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { failed(error, beforeLoading: true) }
    }

    /// Links that open a new window (target=_blank) load in the same window instead.
    nonisolated func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                             for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        MainActor.assumeIsolated { if navigationAction.targetFrame == nil { webView.load(navigationAction.request) } }
        return nil
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            note("browser closed")
            window = nil
            stop()
        }
    }
}

/// The user content controller retains its handlers; this breaks the cycle back to Portal.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var portal: Portal?
    init(_ p: Portal) { portal = p }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        MainActor.assumeIsolated { portal?.receive(body) }
    }
}
