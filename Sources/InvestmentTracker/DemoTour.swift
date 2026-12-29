// The recorded demo tour (scripts/record-demo.sh): `-demo` with DEMO_TOUR=<movie.mp4> plays a scripted walk through the demo ledger (dashboard,
// a month's balances captured from a made-up portal, then the setup pages), moving the pointer to what it uses, and
// records the app's windows to a 1920×1080 movie through the separate Demo Recorder app (scripts/demo-recorder). A timeline of the steps is written beside the movie (.json), for
// lining up a voiceover. DEMO_TOUR_SCRIPT=hero plays the short marketing tour (narration: scripts/hero-narration.txt)
// instead of the full one. The app quits when the tour ends. Used only to make the demo videos.
import AppKit
import InvestmentTrackerCore
import SwiftUI
import WebKit

@MainActor @Observable
final class DemoTour {
    static let shared = DemoTour()

    /// The tour's settings come from the environment, not the command line: extra launch arguments can stop the app
    /// opening its window. DEMO_TOUR is the movie to record (demo mode only), DEMO_RECORDER the Demo Recorder app,
    /// DEMO_TOUR_TIMING an optional timings file, DEMO_TOUR_SCRIPT=hero the short tour.
    static func env(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 }
    }
    static let output: URL? = LedgerLocation.isDemo ? env("DEMO_TOUR").map { URL(fileURLWithPath: $0) } : nil
    static var isOn: Bool { output != nil }

    /// Dashboard controls the tour sets (the dashboard keeps these in its own state).
    var dim: ChartDimension?
    var range: ChartRange?
    /// Which editor sheet the Accounts page should open ("account" or "institution"), what to type into it
    /// (by field), and a count the sheet saves on.
    var sheet: String?
    var fill: [String: String] = [:]
    var submit = 0
    /// The Settings section to scroll to.
    var scrollTo: String?

    /// Frames of the controls the tour points at, in window coordinates (top-left origin), by name.
    @ObservationIgnored var targets: [String: CGRect] = [:]
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var recorder: DemoRecorder?
    @ObservationIgnored private var marks: [(String, Double)] = []
    @ObservationIgnored private var started = false

    func start(_ model: AppModel) {
        guard Self.isOn, !started else { return }
        started = true
        self.model = model
        Task { await run() }
    }

    // ---------- the script ----------

    private func run() async {
        guard let model, let out = Self.output else { return }
        for _ in 0..<50 where model.window == nil { await pause(0.1) }
        guard let window = model.window else { return finish("no main window") }
        keep = ["dashboardTab", "accountsTab"].map { ($0, UserDefaults.standard.object(forKey: $0)) }

        // A 16:9-ish window in the middle of the main screen, on the dashboard's opening view.
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let size = NSSize(width: min(1260, screen.width - 20), height: min(740, screen.height - 10))
        window.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height),
                        display: true)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        UserDefaults.standard.set(DashboardTab.netWorth.rawValue, forKey: "dashboardTab")
        UserDefaults.standard.set(AccountsTab.accounts.rawValue, forKey: "accountsTab")
        model.shownSection = .dashboard
        dim = .total; range = .oneYear
        if Self.env("DEMO_TOUR_SCRIPT") == "hero" { // a goal the month about to be saved meets
            let year = Calendar.current.component(.year, from: Date())
            model.change { try $0.saveGoal(year: year, cents: 47_500_000, replacing: year) }
        }
        warp(to: screenPoint(window, CGPoint(x: window.frame.width * 0.6, y: 90))) // over the header, not the chart
        // Wait until the window is the active, key one, so it doesn't start out greyed.
        for _ in 0..<40 where !(NSApp.isActive && window.isKeyWindow) {
            NSApp.activate(); window.makeKeyAndOrderFront(nil); await pause(0.1)
        }
        // Start WebKit now, so the portal page doesn't show blank while its first page loads.
        let warm = WKWebView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), configuration: {
            let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); return c
        }())
        warm.loadHTMLString("<p>warm</p>", baseURL: nil)
        await pause(1.5)
        _ = warm

        let rec = DemoRecorder(output: out, window: window)
        do { try await rec.start() } catch { return finish("recording failed: \(error.localizedDescription)") }
        recorder = rec
        await pause(0.3)

        if Self.env("DEMO_TOUR_SCRIPT") == "hero" { await hero(model) } else { await full(model, window) }

        await rec.stop(timeline: marks)
        finish(nil)
    }

    /// The short marketing tour: all of history, one month's balances from a portal, the goal and projection, privacy.
    private func hero(_ model: AppModel) async {
        mark("hook")
        await pause("h.hook", 1.6)
        await click(segment("dash:range", 3, of: 4)); range = .all
        await pause("h.all", 2.8)

        mark("enter")
        await click(target("sidebar:\(SidebarItem.enter.rawValue)")); model.section = .enter
        await pause("h.page", 0.8)
        await capturePortal(model)
        await pause("h.captured", 2.0)
        fillOtherPortals(model)
        await pause("h.filled", 1.2)
        await click(target("enter:save"))
        model.saveEnteredBalances()
        await pause("h.saved", 1.0)

        mark("goal")
        range = .all
        await click(target("sidebar:\(SidebarItem.dashboard.rawValue)")); model.section = .dashboard
        await pause(0.5)
        await glide(target("dash:goal"))
        await pause("h.goal", 1.8)
        await click(segment("dash:tab", 2, of: 3)); UserDefaults.standard.set(DashboardTab.projection.rawValue, forKey: "dashboardTab")
        await pause("h.projection", 2.4)

        mark("private")
        await glide(target("sidebar:private"))
        await pause("h.private", 3.6)

        mark("close")
        await click(segment("dash:tab", 0, of: 3)); UserDefaults.standard.set(DashboardTab.netWorth.rawValue, forKey: "dashboardTab")
        await pause("h.close", 4.0)
        mark("end")
    }

    /// Opens the first portal, signs in, and waits for its balances to be read.
    private func capturePortal(_ model: AppModel) async {
        guard let first = model.profiles.first, let window = model.window else { return finish("the demo has no portals") }
        mark("portal")
        await click(target("open:\(first.id)"))
        model.portal.windowFrame = window.frame
        model.portal.watchInterval = .milliseconds(700)
        model.portal.open(first)
        await pause("e.load", 1.3) // the page loads and the app fills in the username
        if let r = await pageRect("#password") { await click(CGPoint(x: r.minX + 40, y: r.midY)) }
        _ = await js("document.getElementById('password').focus()")
        for n in 1...10 {
            _ = await js("document.getElementById('password').value = '\(String(repeating: "x", count: n))'")
            await pause(0.07)
        }
        await pause("e.typed", 0.4)
        if let r = await pageRect("#go") { await click(CGPoint(x: r.midX, y: r.midY)) }
        _ = await js("document.getElementById('f').requestSubmit()")
        mark("signedIn")
        for _ in 0..<100 where model.portal.profile != nil { await pause(0.1) } // read twice, then closed
        mark("captured")
    }

    /// Every other account at once: the other portals, then the pension typed in.
    private func fillOtherPortals(_ model: AppModel) {
        for p in model.profiles.dropFirst() {
            let payload = DemoPortal.payload(p, model)
            model.enter.receive(p, payload, model.parse(p, payload))
        }
        for r in model.enter.unset {
            model.enter.setValue(r.id, Fmt.money(DemoPortal.thisMonth(r.account, prior: r.priorCents)))
        }
    }

    private func full(_ model: AppModel, _ window: NSWindow) async {
        // 1. The dashboard: the last year month by month, then 3 years and all of history; then each breakdown,
        //    the change chart (yearly, then monthly) and the projection.
        mark("dashboard")
        await pause("d.1y", 2.0)
        mark("3y")
        await click(segment("dash:range", 2, of: 4)); range = .threeYears
        await pause("d.3y", 1.8)
        mark("all")
        await click(segment("dash:range", 3, of: 4)); range = .all
        await pause("d.all", 1.9)
        mark("owner")
        await click(segment("dash:dim", 1, of: 4)); dim = .owner
        await pause("d.owner", 1.9)
        mark("institution")
        await click(segment("dash:dim", 2, of: 4)); dim = .institution
        await pause("d.inst", 1.8)
        mark("bucket")
        await click(segment("dash:dim", 3, of: 4)); dim = .bucket
        await pause("d.bucket", 1.8)
        mark("change")
        await click(segment("dash:tab", 1, of: 3)); UserDefaults.standard.set(DashboardTab.change.rawValue, forKey: "dashboardTab")
        await pause("d.change", 1.9)
        mark("change1y")
        await click(segment("dash:range", 1, of: 4)); range = .oneYear
        await pause("d.change1y", 1.9)
        mark("projection")
        await click(segment("dash:tab", 2, of: 3)); UserDefaults.standard.set(DashboardTab.projection.rawValue, forKey: "dashboardTab")
        await pause("d.projection", 2.6)

        // 2. This month's balances: one portal, start to finish.
        mark("enter")
        await click(target("sidebar:\(SidebarItem.enter.rawValue)")); model.section = .enter
        await pause("e.page", 1.8)
        await capturePortal(model)
        await pause("e.captured", 2.0)

        // 3. Every other account at once: the other portals, then the pension typed in.
        mark("filled")
        for p in model.profiles.dropFirst() {
            let payload = DemoPortal.payload(p, model)
            model.enter.receive(p, payload, model.parse(p, payload))
            await pause(0.3)
        }
        for r in model.enter.unset {
            model.enter.setValue(r.id, Fmt.money(DemoPortal.thisMonth(r.account, prior: r.priorCents)))
        }
        await pause("e.filled", 1.9)
        mark("save")
        await click(target("enter:save"))
        model.saveEnteredBalances()
        await pause("e.ledger", 2.0)

        // 4. Setting up: the accounts, then adding an institution with its portal and a sign-in, then an account
        //    there with the text that finds it on the portal page, then the owners.
        mark("accounts")
        await click(target("sidebar:\(SidebarItem.accounts.rawValue)")); model.section = .accounts
        await pause("s.accounts", 1.7)
        mark("institutions")
        // The tab picker sits centred in a wider frame: its segments span about 265 points.
        await click(segment("accounts:tab", 1, of: 3, width: 265)); UserDefaults.standard.set(AccountsTab.institutions.rawValue, forKey: "accountsTab")
        await pause("s.institutions", 1.5)
        mark("addInstitution")
        await click(screenPoint(window, CGPoint(x: window.frame.width - 359, y: 26))) // the toolbar's + button
        fill = [:]; sheet = "institution"
        await pause("s.instSheet", 0.6)
        await click(target("sheet:inst:name")); await type("name", "Cedar Trust")
        await click(target("sheet:inst:url")); await type("url", "online.cedartrust.example/sign-in")
        await pause(0.3)
        await click(target("sheet:inst:addSignIn")); fill["login"] = ""
        await pause(0.5)
        await click(target("sheet:inst:login")); await type("login", "alex.cedar")
        await click(target("sheet:inst:owner")); fill["signinOwner"] = "Alex"
        await pause("s.instFilled", 1.0)
        await click(target("sheet:inst:add")); submit += 1; sheet = nil
        await pause("s.instAdded", 1.4)
        mark("addAccount")
        await click(segment("accounts:tab", 0, of: 3, width: 265)); UserDefaults.standard.set(AccountsTab.accounts.rawValue, forKey: "accountsTab")
        await pause(0.5)
        await click(screenPoint(window, CGPoint(x: window.frame.width - 359, y: 26)))
        fill = [:]; sheet = "account"
        await pause("s.acctSheet", 0.6)
        await click(target("sheet:acct:institution")); fill["institution"] = "Cedar Trust"
        await pause(0.5)
        await click(target("sheet:acct:owner")); fill["owner"] = "Alex"
        await pause(0.4)
        await click(target("sheet:acct:name")); await type("name", "High Interest Savings")
        await click(target("sheet:acct:bucket")); await type("bucket", "Non-Registered")
        await click(target("sheet:acct:match")); await type("match", "55-10-24680")
        await pause("s.acctFilled", 2.2) // the help under the field explains how capture finds the account
        await click(target("sheet:acct:add")); submit += 1; sheet = nil
        await pause("s.acctAdded", 1.4)
        mark("owners")
        await click(segment("accounts:tab", 2, of: 3, width: 265)); UserDefaults.standard.set(AccountsTab.owners.rawValue, forKey: "accountsTab")
        await pause("s.owners", 1.9)

        // 5. Settings, section by section.
        mark("settings")
        scrollTo = nil
        await click(target("sidebar:\(SidebarItem.settings.rawValue)")); model.section = .settings
        await pause(0.6)
        await glide(target("settings:Annual goals"))
        await pause("g.goals", 2.4)
        mark("plan")
        scrollTo = "plan"
        await pause(1.0)
        await glide(target("settings:Savings plan"))
        await pause("g.plan", 2.6)
        mark("capture")
        await glide(target("settings:Portal capture"))
        await pause("g.capture", 2.2)
        mark("end")
    }

    /// Types `text` into a sheet field, a few letters at a time.
    private func type(_ key: String, _ text: String) async {
        var s = ""
        for (n, ch) in text.enumerated() {
            s.append(ch)
            if n % 3 == 2 || n == text.count - 1 { fill[key] = s; await pause(0.03) }
        }
        await pause(0.1)
    }

    /// The user's own page and tab choices, put back when the tour ends.
    @ObservationIgnored private var keep: [(String, Any?)] = []

    private func finish(_ problem: String?) {
        for (k, v) in keep { UserDefaults.standard.set(v, forKey: k) }
        if let problem { FileHandle.standardError.write(Data("demo tour: \(problem)\n".utf8)) }
        NSApp.terminate(nil)
    }

    private func mark(_ name: String) { marks.append((name, recorder?.elapsed ?? 0)) }

    private func pause(_ s: Double) async { try? await Task.sleep(for: .milliseconds(Int(s * 1000))) }

    /// A named pause in the script, which DEMO_TOUR_TIMING=<file.json> ({"d.3y": 2.5, ...}) can lengthen or shorten
    /// without rebuilding (a rebuild makes macOS ask for screen-recording permission again).
    private func pause(_ key: String, _ s: Double) async { await pause(Self.timing[key] ?? s) }

    private static let timing: [String: Double] = {
        guard let path = env("DEMO_TOUR_TIMING"), let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Double] else { return [:] }
        return d
    }()

    // ---------- pointing ----------

    /// A named control's centre on screen.
    /// Names starting "sheet:" are inside the sheet over the main window.
    private func target(_ name: String) -> CGPoint? {
        guard let main = model?.window, let r = targets[name] else { return nil }
        let w = name.hasPrefix("sheet:") ? (main.attachedSheet ?? main) : main
        return screenPoint(w, CGPoint(x: r.midX, y: r.midY))
    }

    /// The middle of segment `i` of a segmented control with `n` segments.
    /// `width`: the control's own width when it sits centred in a wider frame.
    private func segment(_ name: String, _ i: Int, of n: Int, width: CGFloat? = nil) -> CGPoint? {
        guard let w = model?.window, let r = targets[name] else { return nil }
        let cw = min(width ?? r.width, r.width), x0 = r.midX - cw / 2
        return screenPoint(w, CGPoint(x: x0 + cw * (CGFloat(i) + 0.5) / CGFloat(n), y: r.midY))
    }

    /// Window coordinates (top-left origin) → global display coordinates (top-left origin), as the pointer uses.
    private func screenPoint(_ w: NSWindow, _ p: CGPoint) -> CGPoint {
        let cocoa = NSPoint(x: w.frame.minX + p.x, y: w.frame.maxY - p.y)
        return CGPoint(x: cocoa.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - cocoa.y)
    }

    private func warp(to p: CGPoint) { CGWarpMouseCursorPosition(p) }

    /// Glides the pointer to `p`, then shows a click there.
    private func click(_ p: CGPoint?) async {
        guard let p else { return }
        await glide(p)
        await pause(0.1)
        ClickRing.show(at: p)
        await pause(0.12)
    }

    /// Glides the pointer to `p`, without clicking.
    private func glide(_ p: CGPoint?) async {
        guard let p else { return }
        let from = CGEvent(source: nil)?.location ?? p
        let d = hypot(p.x - from.x, p.y - from.y)
        let steps = max(8, min(24, Int(d / 24)))
        for k in 1...steps {
            let t = Double(k) / Double(steps)
            let e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            warp(to: CGPoint(x: from.x + (p.x - from.x) * e, y: from.y + (p.y - from.y) * e))
            await pause(0.016)
        }
    }

    // ---------- the portal page ----------

    private func js(_ source: String) async -> Any? {
        guard let wv = model?.portal.demoWebView else { return nil }
        return try? await wv.evaluateJavaScript(source)
    }

    /// An element of the portal page, in global display coordinates.
    private func pageRect(_ selector: String) async -> CGRect? {
        guard let wv = model?.portal.demoWebView, let w = wv.window,
              let a = await js("(() => { const r = document.querySelector('\(selector)')?.getBoundingClientRect(); return r ? [r.x, r.y, r.width, r.height] : null })()") as? [Double],
              a.count == 4 else { return nil }
        let inView = NSRect(x: a[0], y: wv.isFlipped ? a[1] : wv.bounds.height - a[1] - a[3], width: a[2], height: a[3])
        let s = w.convertToScreen(wv.convert(inView, to: nil))
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: s.minX, y: top - s.maxY, width: s.width, height: s.height)
    }
}

extension View {
    /// Lets the recorded demo tour find this control. Does nothing otherwise.
    @ViewBuilder
    func demoTarget(_ name: String) -> some View {
        if DemoTour.isOn {
            onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { DemoTour.shared.targets[name] = $0 }
        } else {
            self
        }
    }
}

/// A ring that expands and fades where the tour clicks. Its own small window, so it shows over the portal too.
@MainActor
enum ClickRing {
    static func show(at p: CGPoint) {
        let size: CGFloat = 46
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let w = NSWindow(contentRect: NSRect(x: p.x - size / 2, y: top - p.y - size / 2, width: size, height: size),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .popUpMenu
        w.isReleasedWhenClosed = false
        let v = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        v.wantsLayer = true
        let ring = CAShapeLayer()
        ring.frame = v.bounds
        ring.path = CGPath(ellipseIn: v.bounds.insetBy(dx: 4, dy: 4), transform: nil)
        ring.fillColor = NSColor(red: 0.04, green: 0.43, blue: 0.54, alpha: 0.22).cgColor
        ring.strokeColor = NSColor(red: 0.04, green: 0.43, blue: 0.54, alpha: 0.9).cgColor
        ring.lineWidth = 2.5
        v.layer?.addSublayer(ring)
        w.contentView = v
        w.orderFrontRegardless()

        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.35; grow.toValue = 1.0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0; fade.toValue = 0.0
        let both = CAAnimationGroup()
        both.animations = [grow, fade]
        both.duration = 0.45
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.opacity = 0
        ring.add(both, forKey: "click")
        Task { try? await Task.sleep(for: .milliseconds(500)); w.close() }
    }
}

// ---------- recording ----------

/// Starts the separate Demo Recorder app (scripts/demo-recorder), which records this app's windows inside the main
/// window's frame. It lives apart so rebuilding Investment Tracker doesn't make macOS ask for screen-recording
/// permission again. Control goes through files in a folder beside the movie: `started` (the first frame's host
/// time, written by the recorder), `stop` (written here), `done` (written by the recorder once the movie is saved).
@MainActor
final class DemoRecorder {
    private let output: URL
    private let control: URL
    private let rect: CGRect
    private let scale: CGFloat
    private var startTime: Double?

    init(output: URL, window: NSWindow) {
        self.output = output
        control = output.deletingPathExtension().appendingPathExtension("control")
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        rect = CGRect(x: window.frame.minX, y: top - window.frame.maxY, width: window.frame.width, height: window.frame.height)
        scale = window.backingScaleFactor
    }

    /// Seconds since the first recorded frame.
    var elapsed: Double { startTime.map { CACurrentMediaTime() - $0 } ?? 0 }

    func start() async throws {
        guard let recorderApp = DemoTour.env("DEMO_RECORDER") else {
            throw CaptureFailure(message: "Set DEMO_RECORDER to the Demo Recorder app.")
        }
        let fm = FileManager.default
        try? fm.removeItem(at: control)
        try fm.createDirectory(at: control, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", recorderApp, "--args", "--pid", "\(getpid())", "--out", output.path, "--control", control.path,
                       "--rect", "\(rect.minX),\(rect.minY),\(rect.width),\(rect.height)", "--scale", "\(scale)"]
        try p.run()
        let started = control.appendingPathComponent("started")
        for _ in 0..<300 {
            if let s = try? String(contentsOf: started, encoding: .utf8) {
                if let t = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) { startTime = t; return }
                throw CaptureFailure(message: s)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        throw CaptureFailure(message: "Demo Recorder didn't start (has it been allowed to record the screen?).")
    }

    func stop(timeline: [(String, Double)]) async {
        let end = elapsed
        try? Data().write(to: control.appendingPathComponent("stop"))
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: control.appendingPathComponent("done").path) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let json: [String: Any] = ["duration": end, "marks": timeline.map { ["name": $0.0, "t": ($0.1 * 100).rounded() / 100] }]
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) {
            try? data.write(to: output.deletingPathExtension().appendingPathExtension("json"))
        }
        try? FileManager.default.removeItem(at: control)
    }
}
