// Demo mode's made-up bank portals. The demo's institutions have portal addresses on `.example` hosts, which don't
// exist; in demo mode the portal window serves these pages instead (through the `demoportal:` scheme), so Enter
// balances can be tried end to end: a sign-in page whose username the app pre-fills, then an accounts page whose
// balances the generic reader picks up. Nothing here is used outside demo mode.
import AppKit
import InvestmentTrackerCore
import WebKit

@MainActor
enum DemoPortal {
    static let scheme = "demoportal"

    /// True for the demo's invented portal addresses.
    static func handles(_ url: URL) -> Bool {
        LedgerLocation.isDemo && (url.host() ?? "").hasSuffix(".example")
    }

    /// https://online.maplewoodbank.example/sign-in → demoportal://online.maplewoodbank.example/sign-in
    static func local(_ url: URL) -> URL {
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        c?.scheme = scheme
        return c?.url ?? url
    }

    /// This month's made-up balance for an account: last month's plus a small, steady gain (and a month of
    /// contributions for the pension, which has no portal).
    static func thisMonth(_ a: Account, prior: Int64?) -> Int64 {
        let p = Double(prior ?? 0)
        let h = a.id.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) }
        let gain = a.name.localizedCaseInsensitiveContains("savings") ? 0.0028 : 0.004 + Double(h % 140) / 10_000
        return Int64((p * (1 + gain)).rounded()) + ((a.matchText ?? "").isEmpty ? 95_000 : 0)
    }

    struct Line { let name: String; let number: String; let cents: Int64 }

    /// What a sign-in's accounts page lists: the accounts the app would look for there, at this month's balances.
    static func lines(_ p: PortalProfile, _ model: AppModel) -> [Line] {
        model.enter.loadIfNeeded()
        let prior = Dictionary(model.enter.rows.map { ($0.id, $0.priorCents) }, uniquingKeysWith: { a, _ in a })
        return model.readableAccounts(p).compactMap { r in
            guard let a = model.accounts.first(where: { $0.id == r.id }) else { return nil }
            let number = r.matchText.contains(where: \.isNumber) ? r.matchText : "88-31-70412"
            return Line(name: a.name, number: number, cents: thisMonth(a, prior: prior[a.id] ?? nil))
        }
    }

    /// The accounts page as the reader would see it, for filling a sign-in's balances without opening its window.
    static func payload(_ p: PortalProfile, _ model: AppModel) -> PagePayload {
        let ls = lines(p, model)
        let rows = [["Account", "Account number", "Balance"]] + ls.map { [$0.name, $0.number, Fmt.money($0.cents)] }
        return PagePayload(url: "https://\(p.url.host() ?? "")/accounts", title: "\(p.institutionName) — Accounts",
                           text: rows.map { $0.joined(separator: "  ") }.joined(separator: "\n"), rows: rows)
    }

    // ---------- pages ----------

    struct Brand { let name: String; let color: String; let accent: String; let tagline: String; let signInTitle: String }

    static func brand(_ host: String) -> Brand {
        host.contains("northstar")
            ? Brand(name: "Northstar Investing", color: "#14213d", accent: "#f2a541", tagline: "Invest with direction",
                    signInTitle: "Log in to Northstar")
            : Brand(name: "Maplewood Bank", color: "#1f5135", accent: "#c8553d", tagline: "Banking that grows with you",
                    signInTitle: "Sign in to Online Banking")
    }

    /// The page for a `demoportal:` address: the sign-in page, or (after signing in) the accounts page.
    static func page(_ url: URL, _ model: AppModel) -> String {
        let b = brand(url.host() ?? "")
        let path = url.path()
        if path.contains("accounts") || path.contains("portfolio"), let p = model.portal.profile {
            return accountsPage(b, owner: p.owner, lines: lines(p, model))
        }
        return signInPage(b, next: url.host()?.contains("northstar") == true ? "/portfolio" : "/accounts")
    }

    private static func shell(_ b: Brand, title: String, nav: String, body: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>\(b.name) — \(title)</title>
        <style>
          * { box-sizing: border-box; }
          body { margin: 0; font: 15px -apple-system, "Helvetica Neue", sans-serif; color: #1d2329; background: #f3f4f1; }
          header { background: \(b.color); color: #fff; padding: 0 40px; height: 64px; display: flex; align-items: center; gap: 14px; }
          .logo { width: 30px; height: 30px; border-radius: 8px; background: \(b.accent); display: grid; place-items: center; font-weight: 700; }
          .brand { font-size: 20px; font-weight: 650; letter-spacing: .2px; }
          nav { margin-left: auto; display: flex; gap: 26px; font-size: 14px; opacity: .9; }
          nav b { border-bottom: 2px solid \(b.accent); padding-bottom: 4px; }
          main { max-width: 920px; margin: 44px auto; padding: 0 40px; }
          .card { background: #fff; border-radius: 14px; box-shadow: 0 1px 2px rgba(0,0,0,.06), 0 8px 24px rgba(0,0,0,.06); padding: 34px 38px; }
          footer { text-align: center; color: #7a8086; font-size: 12px; margin-top: 26px; }
        </style></head><body>
        <header><div class="logo">\(b.name.prefix(1))</div><div class="brand">\(b.name)</div><nav>\(nav)</nav></header>
        <main>\(body)<footer>\(b.name) is a fictional institution used by the Investment Tracker demo.</footer></main>
        </body></html>
        """
    }

    private static func signInPage(_ b: Brand, next: String) -> String {
        shell(b, title: "Sign in", nav: "<span>Personal</span><span>Business</span><span>Help</span>", body: """
        <style>
          .signin { max-width: 420px; margin: 20px auto 0; }
          h1 { font-size: 24px; margin: 0 0 4px; } .sub { color: #69707a; margin: 0 0 26px; }
          label { display: block; font-size: 13px; font-weight: 600; margin: 16px 0 6px; }
          input[type=text], input[type=password] { width: 100%; height: 44px; border: 1px solid #c9ced3; border-radius: 9px; padding: 0 14px; font-size: 16px; }
          input:focus { outline: 2px solid \(b.color); border-color: transparent; }
          .row { display: flex; align-items: center; gap: 8px; margin: 18px 0 24px; font-size: 14px; color: #4a5158; }
          button { width: 100%; height: 46px; border: 0; border-radius: 9px; background: \(b.color); color: #fff; font-size: 16px; font-weight: 600; }
          button[disabled] { opacity: .75; }
          .spin { display: inline-block; width: 14px; height: 14px; border: 2px solid rgba(255,255,255,.4); border-top-color: #fff; border-radius: 50%; animation: s .7s linear infinite; vertical-align: -2px; margin-right: 8px; }
          @keyframes s { to { transform: rotate(360deg); } }
          .forgot { display: block; text-align: center; margin-top: 18px; color: \(b.color); font-size: 14px; }
        </style>
        <div class="card signin">
          <h1>\(b.signInTitle)</h1><p class="sub">\(b.tagline)</p>
          <form id="f" action="\(next)" method="get">
            <label for="username">Username</label><input type="text" id="username" name="u" autocomplete="username">
            <label for="password">Password</label><input type="password" id="password" autocomplete="current-password">
            <div class="row"><input type="checkbox" checked> Remember my username</div>
            <button id="go" type="submit">Sign in</button>
            <a class="forgot">Forgot your password?</a>
          </form>
        </div>
        <script>
          document.getElementById('f').addEventListener('submit', (e) => {
            e.preventDefault();
            const go = document.getElementById('go');
            go.disabled = true; go.innerHTML = '<span class="spin"></span>Signing in…';
            const u = encodeURIComponent(document.getElementById('username').value);
            setTimeout(() => { location.href = '\(next)?u=' + u; }, 650);
          });
        </script>
        """)
    }

    private static func accountsPage(_ b: Brand, owner: String?, lines: [Line]) -> String {
        let total = lines.reduce(Int64(0)) { $0 + $1.cents }
        let rows = lines.map {
            "<tr><td><b>\($0.name)</b></td><td class=num>\($0.number)</td><td class=amt>\(Fmt.money($0.cents))</td></tr>"
        }.joined()
        let hello = owner.map { "Welcome back, \($0)" } ?? "Welcome back, Morgan household"
        return shell(b, title: "Accounts", nav: "<b>Accounts</b><span>Transfers</span><span>Pay bills</span><span>Statements</span><span>Sign out</span>", body: """
        <style>
          h1 { font-size: 26px; margin: 0 0 6px; } .sub { color: #69707a; margin: 0 0 26px; }
          table { width: 100%; border-collapse: collapse; }
          th { text-align: left; font-size: 12px; text-transform: uppercase; letter-spacing: .6px; color: #7a8086; padding: 0 0 10px; border-bottom: 1px solid #e3e6e8; }
          td { padding: 16px 0; border-bottom: 1px solid #eef0f1; font-size: 16px; }
          th:last-child, .amt { text-align: right; } .num { color: #69707a; font-variant-numeric: tabular-nums; }
          .amt { font-variant-numeric: tabular-nums; font-weight: 600; }
          .tot td { border-bottom: 0; font-weight: 700; padding-top: 18px; }
          .fade { animation: in .35s ease-out; } @keyframes in { from { opacity: 0; transform: translateY(6px); } }
        </style>
        <div class="fade"><h1>\(hello)</h1><p class="sub">Balances as of today</p>
        <div class="card"><table>
          <tr><th>Account</th><th>Account number</th><th>Balance</th></tr>\(rows)
          <tr class="tot"><td>Total</td><td></td><td class="amt">\(Fmt.money(total))</td></tr>
        </table></div></div>
        """)
    }
}

/// Serves DemoPortal's pages to the portal window.
final class DemoPortalSchemeHandler: NSObject, WKURLSchemeHandler {
    let page: @MainActor (URL) -> String
    init(page: @escaping @MainActor (URL) -> String) { self.page = page }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        MainActor.assumeIsolated {
            guard let url = task.request.url else { return }
            let data = Data(page(url).utf8)
            task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: data.count, textEncodingName: "utf-8"))
            task.didReceive(data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
