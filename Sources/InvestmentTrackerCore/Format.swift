// Money and month formatting, matching the web app's client/src/format.ts character for character.
// Integer maths only: no floating point touches a cent value on its way to the screen.
import Foundation

public enum Fmt {
    private static func grouped(_ n: Int64) -> String { grouped(digits: String(n)) }

    /// "1234567" → "1,234,567". Works on the digit string, so any length is safe.
    private static func grouped(digits s: String) -> String {
        var out = ""
        for (i, c) in s.enumerated() {
            if i > 0 && (s.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return out
    }

    /// "$1,234.56", or "$1,235" with decimals: false. nil → "—".
    public static func money(_ cents: Int64?, decimals: Bool = true) -> String {
        guard let cents else { return "—" }
        let neg = cents < 0, a = cents.magnitude
        let body: String
        if decimals {
            body = "$" + grouped(Int64(a / 100)) + "." + String(format: "%02d", Int(a % 100))
        } else {
            body = "$" + grouped(Int64((a + 50) / 100)) // round half up, like Intl
        }
        return neg ? "-" + body : body
    }

    /// "+$1,234.56" / "−$1,234.56" (true minus sign) / "$0.00".
    public static func signedMoney(_ cents: Int64?, decimals: Bool = true) -> String {
        guard let cents else { return "—" }
        return (cents > 0 ? "+" : cents < 0 ? "−" : "") + money(Int64(cents.magnitude), decimals: decimals)
    }

    /// "+0.29%" with 2 decimals (web: signedPct).
    public static func signedPct(_ p: Double?, digits: Int = 2) -> String {
        guard let p else { return "—" }
        return (p > 0 ? "+" : p < 0 ? "−" : "") + String(format: "%.\(digits)f%%", abs(p) * 100)
    }

    /// Whole dollars for chart axes: "$1,250,000".
    public static func axisMoney(_ cents: Int64) -> String {
        let d = (Double(cents) / 100).rounded()
        return (d < 0 ? "-" : "") + "$" + grouped(Int64(abs(d)))
    }

    /// "+$4,067" / "−$12" (whole dollars, for bar labels).
    public static func shortMoney(_ cents: Int64) -> String {
        (cents > 0 ? "+" : cents < 0 ? "−" : "") + money(Int64(cents.magnitude), decimals: false)
    }

    /// "+$1.25M" / "−$42k" / "+$900", for crowded bar labels.
    public static func compactMoney(_ cents: Int64) -> String {
        let d = Double(cents.magnitude) / 100
        let v = d >= 1e6 ? String(format: "%.2fM", d / 1e6) : d >= 1e3 ? "\(Int((d / 1e3).rounded()))k" : "\(Int(d.rounded()))"
        return (cents > 0 ? "+" : cents < 0 ? "−" : "") + "$" + v
    }

    private static let MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "2026-12" → "Dec 2026".
    public static func monthLabel(_ m: String) -> String {
        let p = m.split(separator: "-")
        guard p.count >= 2, let mo = Int(p[1]), (1...12).contains(mo) else { return m }
        return "\(MON[mo - 1]) \(p[0])"
    }

    /// "2026-12" → "Dec ’26".
    public static func shortMonth(_ m: String) -> String {
        let p = m.split(separator: "-")
        guard p.count >= 2, let mo = Int(p[1]), (1...12).contains(mo) else { return m }
        return "\(MON[mo - 1]) ’\(p[0].suffix(2))"
    }

    /// "1,234.56" / "$1234.5" → integer cents, or nil if invalid. No floating point.
    public static func parseCents(_ input: String) -> Int64? {
        let s = input.filter { !"$, \t".contains($0) }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !parts[0].isEmpty, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
              let whole = Int64(parts[0]) else { return nil }
        var frac: Int64 = 0
        if parts.count == 2 {
            let f = parts[1]
            guard (1...2).contains(f.count), f.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            frac = Int64(f.count == 1 ? f + "0" : String(f))!
        }
        let (w, o1) = whole.multipliedReportingOverflow(by: 100)
        return o1 ? nil : w + frac
    }

    /// Tidies a typed amount into "$1,234.56" (or "$1,235" with decimals: false) once it parses;
    /// leaves invalid text alone so the error stays visible.
    public static func tidyMoneyInput(_ raw: String, decimals: Bool = true) -> String {
        let s = raw.hasSuffix(".") ? String(raw.dropLast()) : raw // "$5." → "$5.00"
        return parseCents(s).map { money($0, decimals: decimals) } ?? raw
    }

    public static let negativeBalanceMessage = "Balances can't be negative. Type 0 for an empty account."

    /// Why the text in an amount box can't be used, or nil if it can (or may yet, being empty or half typed).
    /// "$", commas and spaces are ignored; beyond those it takes digits, one point and at most two decimals.
    public static func moneyInputError(_ raw: String) -> String? {
        var s = Substring(raw.filter { !($0 == "$" || $0 == "," || $0.isWhitespace) })
        let negative = s.first == "-" || s.first == "−"
        if negative { s.removeFirst() }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        let isAmount = parts.count <= 2 && parts.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } }
            && (parts.count < 2 || parts[1].count <= 2)
        if !isAmount { return "Not a number" }
        return negative ? negativeBalanceMessage : nil
    }

    /// What an amount box shows as it is typed or pasted into: tidied by liveMoneyInput, or left exactly as it is
    /// when that would drop something and so change the amount.
    public static func typedMoneyInput(_ raw: String) -> String {
        moneyInputError(raw) == nil ? liveMoneyInput(raw) : raw
    }

    /// Reformats a dollar amount while it is being typed: "1234567.8" → "$1,234,567.8".
    /// Keeps only digits and the first decimal point, at most two decimal places, and drops leading zeros.
    /// Empty input stays empty.
    public static func liveMoneyInput(_ raw: String) -> String {
        var whole = "", frac = "", seenDot = false
        for c in raw {
            if c == "." {
                seenDot = true
            } else if c.isASCII && c.isNumber {
                if !seenDot { whole.append(c) } else if frac.count < 2 { frac.append(c) }
            }
        }
        if whole.isEmpty && !seenDot { return "" }
        let trimmed = String(whole.drop { $0 == "0" })
        return "$" + grouped(digits: trimmed.isEmpty ? "0" : trimmed) + (seenDot ? "." + frac : "")
    }

    /// Adds `delta` months to "YYYY-MM".
    public static func addMonths(_ m: String, _ delta: Int) -> String {
        let p = m.split(separator: "-").compactMap { Int($0) }
        guard p.count == 2 else { return m }
        let idx = p[0] * 12 + (p[1] - 1) + delta
        return String(format: "%04d-%02d", idx / 12, idx % 12 + 1)
    }

    /// Current month as "YYYY-MM".
    public static func currentMonth(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year!, c.month!)
    }
}
