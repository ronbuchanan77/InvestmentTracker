// A ledger set up the way the first version's built-in data was: three owners, four institutions and six accounts
// with fixed IDs, so the ported tests keep checking the same numbers on the version 2 schema.
import Foundation
@testable import InvestmentTrackerCore

enum Fixture {
    static let ron: Int64 = 1, mel: Int64 = 2, joint: Int64 = 3
    static let sunLife: Int64 = 1, manulife: Int64 = 2, cashPool: Int64 = 3, aligned: Int64 = 4
}

func seededLedger(path: String = ":memory:") throws -> LedgerService {
    let L = try LedgerService(path: path)
    try L.db.tx {
        for (id, name, full) in [(Fixture.ron, "Ron", "RONALD BUCHANAN"), (Fixture.mel, "Mel", "MELANIE BUCHANAN"), (Fixture.joint, "Joint", nil)] {
            try L.db.run("INSERT INTO owners (id, name, full_name, sort_order) VALUES (?,?,?,?)", id, name, full, Int(id) * 10)
        }
        for (id, name, url) in [(Fixture.sunLife, "Sun Life", "https://www.sunnet.sunlife.com/signin/mysunlife/home.wca"),
                                (Fixture.manulife, "Manulife", nil), (Fixture.cashPool, "Cash Pool", nil),
                                (Fixture.aligned, "Aligned", "https://clientportal.aligned.digital/signin")] {
            try L.db.run("INSERT INTO institutions (id, name, portal_url, sort_order) VALUES (?,?,?,?)", id, name, url, Int(id) * 10)
        }
        try L.db.run("INSERT INTO sign_ins (institution_id, login_id, owner_id) VALUES (?, 'RONLOGIN', ?), (?, 'MELLOGIN', ?)",
                     Fixture.aligned, Fixture.ron, Fixture.aligned, Fixture.mel)
        let seed: [(String, Int64, String, Int64, String, String, Int, String?)] = [
            ("SUNLIFE-DCPP", Fixture.sunLife, "Sun Life DCPP", Fixture.ron, "DCPP", "Registered", 10, "(DCPP)"),
            ("SUNLIFE-DPSP", Fixture.sunLife, "Sun Life DPSP", Fixture.ron, "DPSP", "Registered", 11, "(DPSP)"),
            ("SUNLIFE-RRSP", Fixture.sunLife, "Sun Life RRSP", Fixture.ron, "RRSP", "Registered", 12, "(RRSP)"),
            ("SUNLIFE-NREG", Fixture.sunLife, "Sun Life NREG", Fixture.ron, "NREG", "Non-Registered", 13, "(NREG)"),
            ("MANULIFE-MEL-RRSP", Fixture.manulife, "Mel - Manulife RRSP", Fixture.mel, "RRSP", "Registered", 30, nil),
            ("CASH-FOR-INVESTING", Fixture.cashPool, "Cash for Investing", Fixture.joint, "Cash", "Non-Registered", 40, nil),
        ]
        for s in seed {
            try L.db.run("INSERT INTO accounts (id, institution_id, name, owner_id, account_type, tax_bucket, sort_order, match_text) VALUES (?,?,?,?,?,?,?,?)",
                         s.0, s.1, s.2, s.3, s.4, s.5, s.6, s.7)
        }
    }
    return L
}

/// Adds an Aligned account with a fixed ID, found on the page by its account number.
func addAligned(_ L: LedgerService, id: String, number: String, owner: Int64, name: String? = nil) throws {
    try L.db.run("INSERT INTO accounts (id, institution_id, name, last4, match_text, owner_id, account_type, tax_bucket) VALUES (?,?,?,?,?,?,'RRSP','Registered')",
                 id, Fixture.aligned, name ?? "Acct \(number.suffix(4))", String(number.suffix(4)), number, owner)
}
