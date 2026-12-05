// Value types returned by LedgerService. Field names follow the web app's API so the two can be compared.
import Foundation

public let OWNERS = ["Ron", "Mel", "Joint"]
public let SOURCES = ["manual", "scrape", "adjustment"]

/// Display text for a stored source value. The stored values stay as they are (existing data depends on them);
/// the labels describe what already happened, so they are past tense where it applies (#6).
public func sourceLabel(_ source: String) -> String {
    switch source {
    case "manual": return "Manual"
    case "scrape": return "Scraped"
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

public struct Account: Identifiable, Hashable, Sendable {
    public let id: String
    public var institution: String
    public var name: String
    public var alias: String?
    public var last4: String?
    public var owner: String
    public var accountType: String
    public var taxBucket: String
    public var sortOrder: Int
    public var active: Bool
    public var createdAt: String

    /// What the UI shows: the alias if one is set, otherwise the name.
    public var displayName: String { alias ?? name }

    init(row r: Row) {
        id = r.string("id") ?? ""
        institution = r.string("institution") ?? ""
        name = r.string("name") ?? ""
        alias = r.string("alias")
        last4 = r.string("last4")
        owner = r.string("owner") ?? ""
        accountType = r.string("account_type") ?? ""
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
    public var institution: String
    public var name: String
    public var accountNumber: String?
    public var owner: String
    public var accountType: String?
    public var taxBucket: String?
    public init(institution: String, name: String, accountNumber: String? = nil, owner: String,
                accountType: String? = nil, taxBucket: String? = nil) {
        self.institution = institution; self.name = name; self.accountNumber = accountNumber
        self.owner = owner; self.accountType = accountType; self.taxBucket = taxBucket
    }
}

/// Fields to change on an account; nil means "leave as is". An empty alias clears it.
public struct AccountPatch: Sendable {
    public var alias: String?
    public var name: String?
    public var owner: String?
    public var taxBucket: String?
    public var active: Bool?
    public var sortOrder: Int?
    public init(alias: String? = nil, name: String? = nil, owner: String? = nil, taxBucket: String? = nil,
                active: Bool? = nil, sortOrder: Int? = nil) {
        self.alias = alias; self.name = name; self.owner = owner; self.taxBucket = taxBucket
        self.active = active; self.sortOrder = sortOrder
    }
}
