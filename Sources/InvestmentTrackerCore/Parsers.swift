// Structure-tolerant portal readers: tuned ones for Sun Life and Aligned (a port of the web app's
// server/capture/parsers.js), and a generic one that finds each account by the text the user gave it.
// Input: the page's visible text plus its table/grid rows (cell text). Selectors are deliberately avoided: we read
// rows and visible text, so small layout changes don't break us. Regexes use NSRegularExpression (ICU), whose
// syntax matches the JavaScript originals for everything used here.
import Foundation

/// Which reader understands a portal's pages. Chosen from the portal's web address.
public enum PortalReader: String, Sendable, CaseIterable {
    case sunlife, aligned, generic
    public var label: String {
        switch self { case .sunlife: "Sun Life"; case .aligned: "Aligned"; case .generic: "Generic" }
    }
    /// The tuned reader for a Sun Life or Aligned portal address; the generic reader for anything else.
    public static func forURL(_ url: String?) -> PortalReader { url.flatMap { detectReader($0) } ?? .generic }
}

/// What the page reader collects: visible text and table rows from every frame.
public struct PagePayload: Sendable, Equatable {
    public var url: String
    public var title: String
    public var text: String
    public var rows: [[String]]
    public init(url: String = "", title: String = "", text: String = "", rows: [[String]] = []) {
        self.url = url; self.title = title; self.text = text; self.rows = rows
    }
}

public struct ParsedRow: Sendable, Equatable {
    public let key: String
    public let accountId: String
    public let name: String
    public let owner: String?
    public let cents: Int64
    public var number: String? = nil
    public var last4: String? = nil
    public var type: String? = nil
    /// For the tuned readers: what identifies the account on the page (Sun Life's plan code, Aligned's account
    /// number), matched against each account's match text. nil for the generic reader, whose accountId is already
    /// the ledger's account.
    public var match: String? = nil
}

public struct Checksum: Sendable, Equatable {
    public let ok: Bool?
    public let sumCents: Int64
    public let totalCents: Int64?
    public let diffCents: Int64?
}

public struct ParseResult: Sendable, Equatable {
    public let reader: PortalReader
    public let rows: [ParsedRow]
    public let checksum: Checksum?
    public let informationalTotalCents: Int64?
    public var skippedResp = 0
    public let warnings: [String]
    /// Generic reader: accounts it looked for and didn't find. Automatic capture waits until this is 0.
    public var notFound = 0
}

/// Owners' names as statements print them, in owner order: (owner, full name).
public typealias HolderNames = [(owner: String, name: String)]

// ---------- matching accounts by their match text ----------

/// A match text reduced to letters and digits, upper-cased: "(DCPP)" → "DCPP", "123-456 7890" → "1234567890".
public func matchKey(_ text: String) -> String {
    String(text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
}

/// True when a tuned reader's identifier (a plan code or a full account number) is this match text: the same
/// letters and digits, or, for a number, ending in the match text's four or more digits ("7890" matches 1234567890).
public func identifierMatches(_ identifier: String, _ matchText: String) -> Bool {
    let id = matchKey(identifier), m = matchKey(matchText)
    guard !m.isEmpty else { return false }
    if id == m { return true }
    return m.count >= 4 && m.allSatisfy(\.isNumber) && id.allSatisfy(\.isNumber) && id.hasSuffix(m)
}

/// True when two match keys (see `matchKey`) could find the same text: equal, or both numbers with one ending the other.
public func matchTextsClash(_ a: String, _ b: String) -> Bool {
    if a == b { return true }
    guard !a.isEmpty, !b.isEmpty, a.allSatisfy(\.isNumber), b.allSatisfy(\.isNumber) else { return false }
    return a.hasSuffix(b) || b.hasSuffix(a)
}

/// How a match text is found in page text. Numbers may be written with spaces, dashes or dots between digits,
/// may be masked in front ("****1234" finds "xxxx1234" and "…1234"), may be just the end of the number shown, and
/// are never read out of a dollar amount.
/// Anything else is found case-insensitively, with any run of spaces between its words.
func matchPattern(_ text: String) -> NSRegularExpression? {
    let t = norm(text)
    guard !t.isEmpty else { return nil }
    let core = t.drop { "*•·xX.… ".contains($0) }
    if !core.isEmpty, core.allSatisfy({ $0.isNumber || " -.".contains($0) }) {
        let digits = core.filter(\.isNumber).map { String($0) }
        guard !digits.isEmpty else { return nil }
        // Leading digits are allowed (typing the last four finds the full number), but never inside an amount:
        // not just after "$", "," or ".", and not followed by more digits or by decimals.
        return rx(#"(?<![0-9$,.])[0-9]*"# + digits.joined(separator: #"[\s\-.]?"#) + #"(?![0-9]|[.,][0-9])"#)
    }
    let words = t.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
    return rx(words.joined(separator: #"\s+"#), ci: true)
}

// ---------- regex helpers ----------

private final class RegexCache: @unchecked Sendable {
    private var cache: [String: NSRegularExpression] = [:]
    private let lock = NSLock()
    func get(_ pattern: String, _ ci: Bool) -> NSRegularExpression {
        let k = (ci ? "i:" : "s:") + pattern
        lock.lock(); defer { lock.unlock() }
        if let r = cache[k] { return r }
        let r = try! NSRegularExpression(pattern: pattern, options: ci ? [.caseInsensitive] : [])
        cache[k] = r
        return r
    }
}
private let regexCache = RegexCache()

func rx(_ pattern: String, ci: Bool = false) -> NSRegularExpression { regexCache.get(pattern, ci) }

extension NSRegularExpression {
    func test(_ s: String) -> Bool { firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    func firstString(_ s: String) -> String? {
        guard let m = firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range, in: s) else { return nil }
        return String(s[r])
    }
    func replaceAll(_ s: String, with template: String) -> String {
        stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}

// ---------- amounts ----------

// A dollar sign is REQUIRED: portals show returns as bare percentages ("9.40%") right next to balances.
private let AMOUNT = #"(-|\x{2212}|\()?\s*\$\s*(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})(?!\d)\)?"#

/// All currency amounts in a string, as integer cents (no floating point).
public func parseAmounts(_ str: String) -> [(cents: Int64, raw: String)] {
    let ns = str as NSString
    return rx(AMOUNT).matches(in: str, range: NSRange(location: 0, length: ns.length)).compactMap { m in
        let whole = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ",", with: "")
        guard let w = Int64(whole), let c = Int64(ns.substring(with: m.range(at: 3))) else { return nil }
        let cents = w * 100 + c
        let negative = m.range(at: 1).location != NSNotFound
        return (negative ? -cents : cents, ns.substring(with: m.range).trimmingCharacters(in: .whitespaces))
    }
}

func norm(_ s: String) -> String { rx(#"\s+"#).replaceAll(s, with: " ").trimmingCharacters(in: .whitespaces) }

/// The column holding balances, from the closest header-like row above row i.
private func balanceColumn(_ rows: [[String]], _ i: Int) -> Int? {
    let width = rows[i].count
    var j = i - 1
    while j >= 0 && j >= i - 40 {
        defer { j -= 1 }
        let r = rows[j]
        if r.count != width { continue }
        if !parseAmounts(r.joined(separator: " ")).isEmpty { continue }
        if let idx = r.firstIndex(where: { rx(#"balance|market value|total value|^value$"#, ci: true).test($0) }) { return idx }
    }
    return nil
}

private func pickAmount(_ rows: [[String]], _ i: Int) -> Int64? {
    let cells = rows[i]
    if let col = balanceColumn(rows, i), col < cells.count, let a = parseAmounts(cells[col]).last { return a.cents }
    return parseAmounts(cells.joined(separator: " ")).last?.cents
}

private func lineRows(_ p: PagePayload) -> [[String]] {
    p.text.components(separatedBy: "\n").map { norm($0.replacingOccurrences(of: "\r", with: "")) }.filter { !$0.isEmpty }.map { [$0] }
}
private func cleanRows(_ p: PagePayload) -> [[String]] {
    p.rows.map { $0.map(norm) }.filter { $0.contains { !$0.isEmpty } }
}

private func nameRegex(_ name: String) -> NSRegularExpression? {
    let parts = norm(name).split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }
    return parts.isEmpty ? nil : rx(parts.joined(separator: #"\s+"#), ci: true)
}

public func holderOwner(_ text: String, _ names: HolderNames) -> String? {
    for (owner, nm) in names { if let re = nameRegex(nm), re.test(text) { return owner } }
    return nil
}

// ---------- Sun Life ----------

public let SUNLIFE_CODES = ["DCPP", "DPSP", "RRSP", "NREG"]

public func parseSunLife(_ payload: PagePayload, toleranceCents: Int = 5) -> ParseResult {
    var warnings: [String] = []
    var found: [String: Int64] = [:]
    var reportedTotal: Int64? = nil
    let totalRe = rx(#"total\s+balance"#, ci: true)

    func scan(_ rows: [[String]], strict: Bool) {
        for i in rows.indices {
            let text = rows[i].joined(separator: " ")
            if totalRe.test(text) && reportedTotal == nil {
                var a = parseAmounts(text)
                if a.isEmpty && i + 1 < rows.count { a = parseAmounts(rows[i + 1].joined(separator: " ")) }
                if let last = a.last { reportedTotal = last.cents }
                continue
            }
            for code in SUNLIFE_CODES {
                let codeRe = rx(strict ? #"\(\#(code)\)"# : #"\b\#(code)\b"#)
                if found[code] != nil || !codeRe.test(text) { continue }
                var cents = pickAmount(rows, i)
                if cents == nil {
                    // The balance is often on a later line (name, then "9.40% (5 years)", then "$54,130.59").
                    // Take the first dollar amount before the next plan or the total line.
                    var j = i + 1
                    while j < rows.count && j <= i + 6 {
                        let t = rows[j].joined(separator: " ")
                        if totalRe.test(t) || SUNLIFE_CODES.contains(where: { rx(#"\b\#($0)\b"#).test(t) }) { break }
                        if let a = parseAmounts(t).last { cents = a.cents; break }
                        j += 1
                    }
                }
                if let cents { found[code] = cents }
            }
        }
    }
    // Strict pass first: the portal writes plan names as "Defined Contribution Pension Plan (DCPP)".
    for rows in [cleanRows(payload), lineRows(payload)] {
        scan(rows, strict: true)
        scan(rows, strict: false)
        if found.count == SUNLIFE_CODES.count && reportedTotal != nil { break }
    }

    var rows: [ParsedRow] = []
    for code in SUNLIFE_CODES {
        guard let c = found[code] else { warnings.append("Sun Life plan \(code) was not found on the page."); continue }
        if c < 0 { warnings.append("Sun Life plan \(code) shows a negative amount; check it.") }
        rows.append(ParsedRow(key: "SUNLIFE-\(code)", accountId: "SUNLIFE-\(code)", name: "Sun Life \(code)", owner: nil, cents: c,
                              type: code, match: code))
    }
    let sum = rows.reduce(Int64(0)) { $0 + $1.cents }
    let checksum: Checksum
    if let total = reportedTotal {
        let diff = sum - total
        checksum = Checksum(ok: abs(diff) <= Int64(toleranceCents), sumCents: sum, totalCents: total, diffCents: diff)
        if checksum.ok == false { warnings.append("The four plan balances do not add up to the page total.") }
    } else {
        warnings.append("The \"Total balance\" figure was not found, so the sum check could not run.")
        checksum = Checksum(ok: nil, sumCents: sum, totalCents: nil, diffCents: nil)
    }
    return ParseResult(reader: .sunlife, rows: rows, checksum: checksum, informationalTotalCents: reportedTotal, warnings: warnings)
}

// ---------- Aligned ----------

private let ACCT = #"\b\d{10}\b"#

public func alignedType(_ text: String) -> String? {
    if rx("spousal", ci: true).test(text) { return "Spousal RRSP" }
    if rx(#"\bRESP\b"#, ci: true).test(text) { return "RESP" }
    if rx(#"\bLIRA\b"#, ci: true).test(text) { return "LIRA" }
    if rx(#"\bTFSA\b"#, ci: true).test(text) { return "TFSA" }
    if rx(#"\bRRSP\b"#, ci: true).test(text) { return "RRSP" }
    if rx(#"non[-\s]?reg|\bcash\b"#, ci: true).test(text) { return "Cash Non-Registered" }
    return nil
}

public func bucketForType(_ type: String?) -> String {
    switch type {
    case "RRSP", "LIRA", "DCPP", "DPSP": "Registered"
    case "Spousal RRSP": "Spousal RRSP"
    case "TFSA": "TFSA"
    default: "Non-Registered"
    }
}

public func parseAligned(_ payload: PagePayload, names: HolderNames) -> ParseResult {
    var warnings: [String] = []
    var order: [String] = []
    var byNumber: [String: ParsedRow] = [:]
    var informationalTotal: Int64? = nil
    var skippedResp = 0
    let acctRe = rx(ACCT)
    let totalish = rx("total|market value", ci: true)
    let marketValue = rx("market value", ci: true)

    func scan(_ rows: [[String]], blockMode: Bool) {
        var holder: String? = nil
        for i in rows.indices {
            let line = rows[i].joined(separator: " ")
            var text = line
            if let hit = holderOwner(line, names) { holder = hit }
            guard let number = acctRe.firstString(line) else {
                if informationalTotal == nil && totalish.test(line) {
                    var a = parseAmounts(line)
                    // The dashboard shows "MARKET VALUE" with the figure on the next line.
                    let next = i + 1 < rows.count ? rows[i + 1].joined(separator: " ") : ""
                    if a.isEmpty && marketValue.test(line) && !acctRe.test(next) && holderOwner(next, names) == nil { a = parseAmounts(next) }
                    if let last = a.last { informationalTotal = last.cents }
                }
                continue
            }
            var cents: Int64?
            if blockMode {
                // Text-line fallback. An account reads "holder / type - number / $balance" (the type may sit on the line above).
                // Take the FIRST amount after the number and stop at the next holder, account number or total line,
                // so a neighbour's name or the page's market-value total is never picked up.
                cents = parseAmounts(line).first?.cents
                var block = [line]
                var j = i + 1
                while cents == nil && j < rows.count && j <= i + 3 {
                    let t = rows[j].joined(separator: " ")
                    if acctRe.test(t) || holderOwner(t, names) != nil || totalish.test(t) { break }
                    block.append(t)
                    if let a = parseAmounts(t).first { cents = a.cents }
                    j += 1
                }
                text = block.joined(separator: " ")
                let above = i > 0 ? rows[i - 1].joined(separator: " ") : ""
                if alignedType(text) == nil && !above.isEmpty && !acctRe.test(above) && parseAmounts(above).isEmpty { text = "\(above) \(text)" }
            } else {
                cents = pickAmount(rows, i)
            }
            let type = alignedType(text)
            let last4 = String(number.suffix(4))
            if type == "RESP" { skippedResp += 1; continue }
            guard let cents else { warnings.append("Account ending \(last4) has no readable balance."); continue }
            // Holder comes from this account's own line or the heading above it, never from lines after it.
            let rowHolder = holderOwner(line, names) ?? holder
            if let prev = byNumber[number] {
                if prev.cents != cents { warnings.append("Account ending \(last4) appears twice with different balances; the first was kept.") }
                continue
            }
            byNumber[number] = ParsedRow(key: "ALIGNED-\(number)", accountId: "ALIGNED-\(number)", name: "\(type ?? "Account") ····\(last4)",
                                         owner: rowHolder, cents: cents, number: number, last4: last4, type: type, match: number)
            order.append(number)
        }
    }

    scan(cleanRows(payload), blockMode: false)
    if byNumber.isEmpty { scan(lineRows(payload), blockMode: true) }
    if informationalTotal == nil {
        for l in lineRows(payload).map({ $0[0] }) where rx("total", ci: true).test(l) && !acctRe.test(l) {
            if let a = parseAmounts(l).last { informationalTotal = a.cents; break }
        }
    }

    let rows = order.map { byNumber[$0]! }
    for r in rows {
        if r.type == nil { warnings.append("Account ending \(r.last4!): account type not recognized.") }
        if r.owner == nil { warnings.append("Account ending \(r.last4!): account holder not recognized.") }
    }
    if rows.isEmpty { warnings.append("No 10-digit account numbers were found on the page.") }
    // Sum check against the page's own total (skipped when RESPs were left out, since the page total includes them).
    if !rows.isEmpty, let total = informationalTotal, skippedResp == 0 {
        let sum = rows.reduce(Int64(0)) { $0 + $1.cents }
        if sum != total {
            warnings.append("The accounts add up to \(Fmt.money(sum)) but the page total is \(Fmt.money(total)); check each balance.")
        }
    }
    return ParseResult(reader: .aligned, rows: rows, checksum: nil, informationalTotalCents: informationalTotal,
                       skippedResp: skippedResp, warnings: warnings)
}

/// The tuned reader a page or portal address belongs to, if any.
public func detectReader(_ url: String, _ title: String = "") -> PortalReader? {
    let s = "\(url) \(title)"
    if rx("sunlife|sunnet", ci: true).test(s) { return .sunlife }
    if rx("aligned", ci: true).test(s) { return .aligned }
    return nil
}

// ---------- generic ----------

/// An account the generic reader looks for.
public struct ReadableAccount: Sendable {
    public let id: String
    public let name: String
    public let owner: String
    public let matchText: String
    public init(id: String, name: String, owner: String, matchText: String) {
        self.id = id; self.name = name; self.owner = owner; self.matchText = matchText
    }
}

/// Reads any portal page: finds each account's match text, then takes the balance from that table row (its balance
/// column if a header names one, else the row's last amount) or, in plain text, the line's last amount, or else the
/// first amount on the next three lines before another account or a total. Accounts not found get a warning.
public func parseGeneric(_ payload: PagePayload, accounts: [ReadableAccount]) -> ParseResult {
    var warnings: [String] = []
    var rows: [ParsedRow] = []
    var notFound = 0
    let patterns = accounts.map { matchPattern($0.matchText) }
    let table = cleanRows(payload), lines = lineRows(payload)
    let totalRe = rx(#"\btotal\b"#, ci: true)

    func isOther(_ text: String, _ k: Int) -> Bool {
        patterns.enumerated().contains { j, p in j != k && p.map { $0.test(text) && !(patterns[k]?.test(text) ?? false) } ?? false }
    }

    for (k, a) in accounts.enumerated() {
        guard let re = patterns[k] else { continue }
        var cents: Int64? = nil
        for i in table.indices where re.test(table[i].joined(separator: " ")) {
            if let c = pickAmount(table, i) { cents = c; break }
        }
        if cents == nil {
            for i in lines.indices where re.test(lines[i][0]) {
                if let c = parseAmounts(lines[i][0]).last?.cents { cents = c; break }
                var j = i + 1
                while j < lines.count && j <= i + 3 {
                    let t = lines[j][0]
                    if isOther(t, k) || totalRe.test(t) { break }
                    if let c = parseAmounts(t).first?.cents { cents = c; break }
                    j += 1
                }
                if cents != nil { break }
            }
        }
        guard let cents else { warnings.append("\(a.name) (\(a.owner)) was not found on the page."); notFound += 1; continue }
        if cents < 0 { warnings.append("\(a.name) shows a negative amount; check it.") }
        rows.append(ParsedRow(key: a.id, accountId: a.id, name: a.name, owner: a.owner, cents: cents))
    }
    if accounts.isEmpty { warnings.append("No accounts at this institution have text to find on the portal page.") }
    return ParseResult(reader: .generic, rows: rows, checksum: nil, informationalTotalCents: nil, warnings: warnings, notFound: notFound)
}

// ---------- diagnostics sanitizer (REQ-18) ----------

/// Names → NAME_<OWNER> (e.g. NAME_RON), then every digit → 0. Full names are masked first so a shared surname stays
/// attached to the right owner.
public func sanitize(_ text: String, names: HolderNames) -> String {
    var out = text
    for (owner, nm) in names {
        if let re = nameRegex(nm) { out = re.replaceAll(out, with: namePlaceholder(owner)) }
    }
    for (owner, nm) in names {
        for w in norm(nm).split(separator: " ") where w.count > 2 {
            out = rx(#"\b\#(NSRegularExpression.escapedPattern(for: String(w)))\b"#, ci: true).replaceAll(out, with: namePlaceholder(owner))
        }
    }
    return rx(#"\d"#).replaceAll(out, with: "0")
}

/// "Mary Jo" → "NAME_MARY_JO". Letters only, so the placeholder can't hold a digit or a template character.
func namePlaceholder(_ owner: String) -> String {
    "NAME_" + owner.uppercased().map { $0.isLetter && $0.isASCII ? String($0) : "_" }.joined()
}

// ---------- diagnostics report (REQ-18) ----------

/// The sanitized text file the user can send for a parser fix: every digit becomes 0, holder names become NAME_*,
/// and access IDs become ACCESS_ID (masked first, since their letters would otherwise survive).
public func diagnosticsReport(log: [String], payload: PagePayload?, parsed: ParseResult?, names: HolderNames,
                              accessIds: [String], date: Date = Date()) -> String {
    func clean(_ t: String) -> String {
        sanitize(accessIds.reduce(t) { $0.replacingOccurrences(of: $1, with: "ACCESS_ID", options: .caseInsensitive) }, names: names)
    }
    var parsedText = "(no capture yet)"
    if let p = parsed {
        let c = p.checksum.map { "ok: \($0.ok.map(String.init) ?? "null"), sum: \($0.sumCents), total: \($0.totalCents.map(String.init) ?? "null"), diff: \($0.diffCents.map(String.init) ?? "null")" } ?? "null"
        parsedText = clean("reader: \(p.reader.rawValue)\nrowCount: \(p.rows.count)\nchecksum: \(c)\nwarnings:\n" + p.warnings.map { "  - \($0)" }.joined(separator: "\n"))
    }
    // Built a step at a time: as one `+` chain, Swift 6.3 gives up type-checking it.
    var lines: [String] = [
        "Investment Tracker capture diagnostics (sanitized: digits replaced with 0, names replaced with NAME_*)",
        "Generated: \(String(isoNow(date).prefix(10)))",
        "", "== Session log ==",
    ]
    lines += log.map(clean)
    let url: String = payload.map { clean($0.url) } ?? ""
    lines += ["", "== Parsed result ==", parsedText, "", "== Page URL ==", url, "", "== Table rows =="]
    let rows: [String] = payload?.rows.map { clean($0.joined(separator: " | ")) } ?? []
    lines += rows
    let text: String = payload.map { clean($0.text) } ?? ""
    lines += ["", "== Visible text ==", text]
    return lines.joined(separator: "\n")
}
