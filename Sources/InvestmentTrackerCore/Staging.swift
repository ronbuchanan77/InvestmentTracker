// Compares parsed portal data with the ledger: New / Updated / Unchanged, unrecognized accounts, missing accounts and
// large changes. A port of server/capture/staging.js. Read-only: nothing is written here.
import Foundation

public let LARGE_CHANGE = 0.2

/// True when a captured balance is far enough from the one before it to be worth checking.
func isLargeChange(_ cents: Int64, from base: Int64?) -> Bool {
    guard let base, base > 0 else { return false }
    return Double(abs(cents - base)) / Double(base) > LARGE_CHANGE
}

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
        public let institutionId: Int64
        public let name: String
        /// What the reader identified it by (plan code or account number): saved as the new account's match text.
        public let matchText: String
        public let owner: String
        /// Guessed from the plan type the reader saw (DCPP → Registered, TFSA → TFSA, …).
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
    public let institutionId: Int64
    public let reader: PortalReader
    public let rows: [StagingRow]
    public let missing: [MissingAccount]
    public let checksum: Checksum?
    public let informationalTotalCents: Int64?
    public let skippedResp: Int
    public let warnings: [String]
}

extension LedgerService {
    /// The ledger account a parsed row is: the generic reader names it directly; a tuned reader's plan code or
    /// account number is matched against the match texts of the institution's accounts. nil when no account, or
    /// more than one, matches.
    func resolve(_ p: ParsedRow, among accounts: [Account]) -> Account? {
        guard let id = p.match else { return accounts.first { $0.id == p.accountId } }
        let hits = accounts.filter { a in a.matchText.map { identifierMatches(id, $0) } ?? false }
        return hits.count == 1 ? hits[0] : nil
    }

    /// Compares a capture with the ledger for `month`. `owner` is the sign-in's owner, if it has one: signing in as
    /// one person says nothing about another person's accounts at the same institution, so the Missing list then
    /// holds that owner's accounts plus those of owners with no sign-in of their own there (joint accounts, say).
    /// Accounts of anyone's that do show up are still captured.
    public func evaluate(_ month: String, _ parsed: ParseResult, institutionId: Int64, owner: String? = nil) throws -> Staging {
        let data = try getMonth(month)
        let byId = Dictionary(data.rows.map { ($0.account.id, $0) }, uniquingKeysWith: { a, _ in a })
        let here = try listAccounts().filter { $0.institutionId == institutionId }
        let inst = try listInstitutions().first { $0.id == institutionId }
        let signedInOwners = Set(inst?.signIns.compactMap(\.ownerName) ?? [])

        var taken = Set<String>()
        let rows = parsed.rows.map { p -> StagingRow in
            // Inactive accounts are matched too: a capture can still record them.
            var acct = resolve(p, among: here)
            if let a = acct, taken.contains(a.id) { acct = nil } // two rows can't fill one account
            if let a = acct { taken.insert(a.id) }
            let cur = acct.flatMap { byId[$0.id] }
            var flags: [String] = []
            var status = "new"
            var existing: Int64? = nil
            if let b = cur?.balanceCents {
                existing = b
                status = b == p.cents ? "unchanged" : "updated"
            }
            if acct == nil { flags.append("unrecognized") }
            if p.owner == nil && acct == nil { flags.append("owner-needed") }
            if isLargeChange(p.cents, from: existing ?? cur?.priorCents) { flags.append("large-change") }
            if p.cents == 0 { flags.append("zero") }
            return StagingRow(
                key: p.key, accountId: acct?.id, name: acct?.displayName ?? p.name,
                last4: acct?.last4 ?? p.last4, owner: acct?.owner ?? p.owner,
                parsedCents: p.cents, existingCents: existing, priorCents: cur?.priorCents, status: status, flags: flags,
                suggest: acct != nil ? nil : .init(
                    institutionId: institutionId, name: p.name, matchText: p.match ?? "", owner: p.owner ?? "",
                    taxBucket: bucketForType(p.type)))
        }

        let missing = data.rows
            .filter { r in
                r.account.active && r.account.institutionId == institutionId && !taken.contains(r.account.id)
                    && (owner == nil || r.account.owner == owner || !signedInOwners.contains(r.account.owner))
                    && (r.priorCents != nil || r.balanceCents != nil)
            }
            .map { MissingAccount(accountId: $0.account.id, name: $0.account.displayName, priorCents: $0.priorCents, existingCents: $0.balanceCents) }

        return Staging(month: data.month, snapshotDate: data.snapshotDate, institutionId: institutionId, reader: parsed.reader,
                       rows: rows, missing: missing, checksum: parsed.checksum, informationalTotalCents: parsed.informationalTotalCents,
                       skippedResp: parsed.skippedResp, warnings: parsed.warnings)
    }
}
