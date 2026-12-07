import Foundation
import Testing
@testable import RotaCore

@Suite("Saved accounts")
struct AccountStoreTests {

    // Glossary: "ODD · toycrane1", the organization and the account's name.
    @Test func namesAreTheOrganizationAndTheEmailsLocalPart() {
        func account(_ id: String, org: String?, email: String?) -> SavedAccount {
            SavedAccount(accountId: id, orgId: ClaudeFixture.org, email: email, orgName: org, savedAt: 0,
                         signIn: SignIn(config: [:], cookieSchema: 24, cookies: []))
        }
        let d = "dddddddd-0000-4000-8000-000000000004", e = "eeeeeeee-0000-4000-8000-000000000005"
        let names = displayNames([
            account(ClaudeFixture.a, org: "ODD", email: "toycrane1@example.com"),
            account(ClaudeFixture.b, org: "ODD", email: "toycrane1@other.com"),
            account(ClaudeFixture.c, org: "riley@example.com's Organization", email: "riley@example.com"),
            account(d, org: "Northwind Labs", email: nil),
            account(e, org: nil, email: nil),
        ])

        #expect(names[ClaudeFixture.a] == "ODD · toycrane1 · aaaaaaaa")
        #expect(names[ClaudeFixture.b] == "ODD · toycrane1 · bbbbbbbb")
        #expect(names[ClaudeFixture.c] == "개인 · riley")
        #expect(names[d] == "Northwind Labs")
        #expect(names[e] == "계정 eeeeeeee")
    }
}

@Suite("Settings window")
struct SettingsStateTests {
    // AC9: an account without a CLI sign-in reads "로그인 필요"; the signed-in account carries "지금".
    @Test func rowsShowEachSignInAndTheCurrentAccount() {
        func account(_ id: String, _ email: String, signedIn: Bool) -> SavedAccount {
            let cookies: [CookieRow] = signedIn ? [["name": .text("sessionKey")]] : []
            return SavedAccount(accountId: id, orgId: ClaudeFixture.org, email: email, orgName: "ODD", savedAt: 0,
                                signIn: SignIn(config: signedIn ? ["oauth:tokenCacheV2": "x"] : [:], cookieSchema: 24, cookies: cookies))
        }
        let rows = SettingsAccountRow.make(
            accounts: [account(ClaudeFixture.b, "toycrane4@example.com", signedIn: true), account(ClaudeFixture.a, "toycrane1@example.com", signedIn: true),
                       account(ClaudeFixture.c, "toycrane@example.com", signedIn: false)],
            current: Identity(account: ClaudeFixture.a, org: ClaudeFixture.org), cliSaved: [ClaudeFixture.a, ClaudeFixture.c])

        #expect(rows.map(\.name) == ["ODD · toycrane", "ODD · toycrane1", "ODD · toycrane4"])
        #expect(rows.map(\.isCurrent) == [false, true, false])
        #expect(rows.map(\.desktopSaved) == [false, true, true])
        #expect(rows.map(\.cliSaved) == [true, true, false])
    }
}
