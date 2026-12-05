// Compares parsed portal data with the ledger: New / Updated / Unchanged, unrecognized accounts, missing accounts and
// large changes. A port of server/capture/staging.js. Read-only: nothing is written here.
import Foundation

public let LARGE_CHANGE = 0.2

public struct StagingRow: Identifiable, Sendable, Equatable {
    public var id: String { key }
    public let key: String
    /// nil when the ledger doesn't know this account yet.
    public let accountId: String?
    public let name: String
    public let last4: String?
    public let owner: String?
    public let parsedCents: Int64
    public let existingCents: Int64?
    public let priorCents: Int64?
    public let status: String          // new | updated | unchanged
    public let flags: [String]         // unrecognized, owner-needed, large-change, zero
    public var registered: Bool { accountId != nil }
    /// For unrecognized accounts: what to register it as.
    public let suggest: Suggestion?

    public struct Suggestion: Sendable, Equatable {
        public let institution: String
        public let name: String
        public let accountNumber: String
        public let owner: String
        public let accountType: String
        public let taxBucket: String
    }
}

public struct MissingAccount: Identifiable, Sendable, Equatable {
    public var id: String { accountId }
    public let accountId: String
    public let name: String
    public let priorCents: Int64?
    public let existingCents: Int64?
}

public struct Staging: Sendable, Equatable {
    public let month: String
    public let snapshotDate: String
    public let institution: Institution
    public let rows: [StagingRow]
    public let missing: [MissingAccount]
    public let checksum: Checksum?
    public let informationalTotalCents: Int64?
    public let skippedResp: Int
    public let warnings: [String]
}

extension LedgerService {
    /// `owner` (Ron or Mel) limits the Missing list to that person's accounts (plus Joint): signing in as Ron says
    /// nothing about Mel's accounts at the same institution. Accounts of anyone's that do show up are still captured.
    public func evaluate(_ month: String, _ parsed: ParseResult, owner: String? = nil) throws -> Staging {
        let data = try getMonth(month)
        let byId = Dictionary(data.rows.map { ($0.account.id, $0) }, uniquingKeysWith: { a, _ in a })
        let known = Dictionary(try listAccounts().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        let rows = parsed.rows.map { p -> StagingRow in
            let acct = known[p.accountId]
            let cur = byId[p.accountId]
            var flags: [String] = []
            var status = "new"
            var existing: Int64? = nil
            if let b = cur?.balanceCents {
                existing = b
                status = b == p.cents ? "unchanged" : "updated"
            }
            if acct == nil { flags.append("unrecognized") }
            if p.owner == nil && acct == nil { flags.append("owner-needed") }
            if let base = existing ?? cur?.priorCents, base > 0, Double(abs(p.cents - base)) / Double(base) > LARGE_CHANGE {
                flags.append("large-change")
            }
            if p.cents == 0 { flags.append("zero") }
            return StagingRow(
                key: p.key, accountId: acct != nil ? p.accountId : nil, name: acct?.name ?? p.name,
                last4: acct?.last4 ?? p.last4, owner: acct?.owner ?? p.owner,
                parsedCents: p.cents, existingCents: existing, priorCents: cur?.priorCents, status: status, flags: flags,
                suggest: acct != nil ? nil : .init(
                    institution: parsed.institution.label, name: p.name, accountNumber: p.number ?? "", owner: p.owner ?? "",
                    accountType: p.type ?? "Other", taxBucket: bucketForType(p.type)))
        }

        let seen = Set(rows.compactMap(\.accountId))
        let missing = data.rows
            .filter { r in
                r.account.active && r.account.institution == parsed.institution.label && !seen.contains(r.account.id)
                    && (owner == nil || r.account.owner == owner || r.account.owner == "Joint")
                    && (r.priorCents != nil || r.balanceCents != nil)
            }
            .map { MissingAccount(accountId: $0.account.id, name: $0.account.displayName, priorCents: $0.priorCents, existingCents: $0.balanceCents) }

        return Staging(month: data.month, snapshotDate: data.snapshotDate, institution: parsed.institution, rows: rows, missing: missing,
                       checksum: parsed.checksum, informationalTotalCents: parsed.informationalTotalCents,
                       skippedResp: parsed.skippedResp, warnings: parsed.warnings)
    }
}
