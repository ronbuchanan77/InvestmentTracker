// What VoiceOver calls each account's controls.
import Foundation
import Testing
@testable import InvestmentTrackerCore

/// Sam's RRSP, and two of Kim's that are both shown as "RRSP" (one by its alias), at one institution.
private func twins() throws -> LedgerService {
    let L = try seededLedger()
    try L.db.run("DELETE FROM accounts")
    let sam = try L.createOwner(name: "Sam").id, kim = try L.createOwner(name: "Kim").id
    let north = try L.createInstitution(name: "Northstar Investing").id
    for (owner, name, match) in [(sam, "RRSP", nil), (kim, "RRSP", "55-1111"), (kim, "Old plan", "55-2222")] as [(Int64, String, String?)] {
        let a = try L.createAccount(NewAccount(institutionId: north, ownerId: owner, name: name, matchText: match))
        if name != "RRSP" { try L.updateAccount(a.id, AccountPatch(alias: "RRSP")) }
    }
    return L
}

@Test func aSpokenNameIncludesTheOwnerAndTheInstitution() throws {
    let accounts = try twins().listAccounts()
    let sam = try #require(accounts.first { $0.owner == "Sam" })
    #expect(sam.spokenName(among: accounts) == "RRSP, Sam, Northstar Investing")
}

@Test func accountsThatStillSoundAlikeAreToldApartByTheirNumber() throws {
    let accounts = try twins().listAccounts()
    let kims = accounts.filter { $0.owner == "Kim" }.map { $0.spokenName(among: accounts) }
    #expect(Set(kims) == ["RRSP, Kim, Northstar Investing, ending 1111", "RRSP, Kim, Northstar Investing, ending 2222"])
}

@Test func balanceBoxesAreNamedByAccountOwnerAndInstitution() throws {
    let L = try twins()
    var p = EnterMonth(try L.getMonth("2026-12"))
    let sam = try #require(p.rows.first { $0.account.owner == "Sam" })
    #expect(p.spokenLabel(sam) == "Balance for RRSP, Sam, Northstar Investing, missing")
    #expect(Set(p.rows.map { p.spokenLabel($0) }).count == p.rows.count)
    p.type(sam.id, "$1.00")
    #expect(p.spokenLabel(sam) == "Balance for RRSP, Sam, Northstar Investing")
}
