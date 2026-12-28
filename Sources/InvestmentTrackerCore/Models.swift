// Value types returned by LedgerService. Field names follow the web app's API so the two can be compared.
import Foundation

public let SOURCES = ["manual", "scrape", "adjustment"]

/// Display text for a stored source value. The stored values stay as they are (existing data depends on them);
/// the labels describe what already happened, so they are past tense where it applies (#6).
public func sourceLabel(_ source: String) -> String {
    switch source {
    case "manual": return "Manual"
    case "scrape": return "Captured"
    case "adjustment": return "Adjusted"
    default: return source
    }
}

/// A user-facing error (the web app's HttpError). `status` keeps the same meaning: 400 bad input, 404 missing, 409 conflict.
public struct LedgerError: Error, LocalizedError, Equatable {
    public let status: Int
    public let message: String
    public init(_ status: Int, _ message: String) { self.status = status; self.message = message }
    public var errorDescription: String? { message }
}

/// Someone who owns accounts. `name` is what the app shows; `fullName` is how statements and portals print it
/// (matched on Aligned pages to tell whose account a row is, and redacted from diagnostics files).
public struct Owner: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var name: String
    public var fullName: String?
    public var sortOrder: Int
    /// How many accounts (active or not) belong to this owner.
    public var accountCount: Int

    init(row r: Row) {
        id = r.int("id") ?? 0
        name = r.string("name") ?? ""
        fullName = r.string("full_name")
        sortOrder = Int(r.int("sort_order") ?? 0)
        accountCount = Int(r.int("account_count") ?? 0)
    }
}

/// One way into an institution's portal: an optional login ID (pre-filled on the sign-in page) and, when the
/// login belongs to one person, that owner.
public struct SignIn: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let institutionId: Int64
    public var loginId: String?
    public var ownerId: Int64?
    public var ownerName: String?

    init(row r: Row) {
        id = r.int("id") ?? 0
        institutionId = r.int("institution_id") ?? 0
        loginId = r.string("login_id")
        ownerId = r.int("owner_id")
        ownerName = r.string("owner_name")
    }
}

/// A bank, brokerage, pension provider or any other place accounts are held. The portal URL is optional: an
/// institution without one has no in-app portal, and its balances are typed in.
public struct Institution: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var name: String
    public var portalURL: String?
    public var sortOrder: Int
    public var accountCount: Int
    public var signIns: [SignIn]

    init(row r: Row, signIns: [SignIn]) {
        id = r.int("id") ?? 0
        name = r.string("name") ?? ""
        portalURL = r.string("portal_url")
        sortOrder = Int(r.int("sort_order") ?? 0)
        accountCount = Int(r.int("account_count") ?? 0)
        self.signIns = signIns
    }
}

public struct Account: Identifiable, Hashable, Sendable {
    public let id: String
    public var institutionId: Int64
    /// The institution's name (joined from `institutions`).
    public var institution: String
    public var name: String
    public var alias: String?
    public var last4: String?
    /// Text that identifies this account on its institution's portal page (an account number, or a label such as
    /// "(DCPP)"). Stored as typed; the UI shows only its last four characters when it looks like a number.
    public var matchText: String?
    public var ownerId: Int64
    /// The owner's name (joined from `owners`).
    public var owner: String
    public var taxBucket: String
    public var sortOrder: Int
    public var active: Bool
    public var createdAt: String

    /// What the UI shows: the alias if one is set, otherwise the name.
    public var displayName: String { alias ?? name }

    /// What VoiceOver calls the account in a control's name: "RRSP, Sam, Northstar Investing", with the account
    /// number's last digits only when another account would otherwise sound the same.
    public func spokenName(among accounts: [Account]) -> String {
        func base(_ a: Account) -> String { "\(a.displayName), \(a.owner), \(a.institution)" }
        let name = base(self)
        guard let last4, accounts.contains(where: { $0.id != id && base($0) == name }) else { return name }
        return "\(name), ending \(last4)"
    }

    init(row r: Row) {
        id = r.string("id") ?? ""
        institutionId = r.int("institution_id") ?? 0
        institution = r.string("institution") ?? ""
        name = r.string("name") ?? ""
        alias = r.string("alias")
        last4 = r.string("last4")
        matchText = r.string("match_text")
        ownerId = r.int("owner_id") ?? 0
        owner = r.string("owner") ?? ""
        taxBucket = r.string("tax_bucket") ?? ""
        sortOrder = Int(r.int("sort_order") ?? 0)
        active = (r.int("active") ?? 1) != 0
        createdAt = r.string("created_at") ?? ""
    }
}

public struct MonthRow: Identifiable, Hashable, Sendable {
    public var id: String { account.id }
    public let account: Account
    public let balanceCents: Int64?
    public let source: String?
    public let originalCents: Int64?
    public let adjusted: Bool
    public let updatedAt: String?
    public let priorCents: Int64?
}

public struct MonthData: Hashable, Sendable {
    public let month: String
    public let snapshotDate: String
    public let exists: Bool
    public let rows: [MonthRow]
}

public struct MonthSummary: Identifiable, Hashable, Sendable {
    public var id: String { month }
    public let month: String
    public let totalCents: Int64
    public let accountCount: Int
    public let incomplete: Bool
}

public struct SeriesAccount: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let owner: String
    public let institution: String
    public let bucket: String
    public let cents: Int64
    public let adjusted: Bool
}

public struct SeriesPoint: Identifiable, Hashable, Sendable {
    public var id: String { month }
    public let month: String
    public let totalCents: Int64
    public let momCents: Int64?
    public let momPct: Double?
    public let byOwner: [String: Int64]
    public let byBucket: [String: Int64]
    public let byInstitution: [String: Int64]
    public let accounts: [SeriesAccount]
    public let missing: [String]
    public let incomplete: Bool
}

public struct AuditEntry: Hashable, Sendable {
    public let action: String
    public let oldCents: Int64?
    public let newCents: Int64?
    public let source: String?
    public let at: String
}

public struct BackupStatus: Hashable, Sendable {
    public let lastBackupAt: String?
    public let daysSince: Int?
    public let reminder: Bool
}

// ----- inputs -----

public struct BalanceEntry: Hashable, Sendable {
    public let accountId: String
    public let cents: Int64
    public init(accountId: String, cents: Int64) { self.accountId = accountId; self.cents = cents }
}

/// A balance read from a portal: `parsedCents` is what the page showed, `cents` what the user is saving.
public struct CapturedEntry: Hashable, Sendable {
    public let accountId: String
    public let parsedCents: Int64
    public let cents: Int64
    public init(accountId: String, parsedCents: Int64, cents: Int64) {
        self.accountId = accountId; self.parsedCents = parsedCents; self.cents = cents
    }
}

public struct NewAccount: Sendable {
    public var institutionId: Int64
    public var ownerId: Int64
    public var name: String
    /// Text that finds this account on the portal page (account number, or a label); optional.
    public var matchText: String?
    public var taxBucket: String?
    public init(institutionId: Int64, ownerId: Int64, name: String, matchText: String? = nil, taxBucket: String? = nil) {
        self.institutionId = institutionId; self.ownerId = ownerId; self.name = name; self.matchText = matchText
        self.taxBucket = taxBucket
    }
}

/// Fields to change on an account; nil means "leave as is". An empty alias or match text clears it.
public struct AccountPatch: Sendable {
    public var alias: String?
    public var name: String?
    public var ownerId: Int64?
    public var institutionId: Int64?
    public var taxBucket: String?
    public var matchText: String?
    public var active: Bool?
    public var sortOrder: Int?
    public init(alias: String? = nil, name: String? = nil, ownerId: Int64? = nil, institutionId: Int64? = nil,
                taxBucket: String? = nil, matchText: String? = nil,
                active: Bool? = nil, sortOrder: Int? = nil) {
        self.alias = alias; self.name = name; self.ownerId = ownerId; self.institutionId = institutionId
        self.taxBucket = taxBucket; self.matchText = matchText
        self.active = active; self.sortOrder = sortOrder
    }
}

/// Tax buckets offered as suggestions (Canadian). Any text is accepted.
public let SUGGESTED_TAX_BUCKETS = ["Registered", "Spousal RRSP", "TFSA", "Non-Registered"]

/// Shows a match text the way the UI may: something that looks like an account number (five or more digits)
/// becomes "····1234"; a label such as "(DCPP)" is shown as is.
public func maskedMatchText(_ text: String?) -> String? {
    guard let t = text?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
    let digits = t.filter(\.isNumber)
    if digits.count >= 5 { return "····" + String(digits.suffix(4)) }
    return t
}
