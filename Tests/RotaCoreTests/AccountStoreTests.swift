import Foundation
import Testing
@testable import RotaCore

@Suite("Saved accounts and the Baton import")
struct AccountStoreTests {

    /// Baton 0.9.0's account file: rota's own format, cookies as {i|r|s|b|n} values.
    private func batonFile(_ id: String, savedAt: Double, email: String) -> Data {
        Data(#"""
        {"accountId":"\#(id)","orgId":"0000000f-0000-4000-8000-00000000000f","email":"\#(email)","orgName":"ODD",
         "savedAt":\#(savedAt),"addedAt":\#(savedAt),"signIn":{"config":{"lastKnownAccountUuid":"\#(id)","oauth:tokenCacheV2":"enc"},
         "cookieSchema":24,"cookies":[{"host_key":{"s":".claude.ai"},"name":{"s":"sessionKey"},"encrypted_value":{"b":"djEwAAAA"},"expires_utc":{"i":"13400000000000000"}}]}}
        """#.utf8)
    }

    private func cliEntry(_ id: String, token: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "claudeAiOauth": ["accessToken": "cli-\(token)", "refreshToken": "rt-\(token)"],
            "oauthAccount": ["accountUuid": id, "organizationUuid": ClaudeFixture.org],
        ], options: .sortedKeys)
    }

    private struct Fixture {
        let root: URL
        let baton: BatonPaths
        let batonSecrets = MemorySecrets()
        let secrets = MemorySecrets()
        let store: AccountStore

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("rota-import-\(UUID().uuidString)")
            baton = BatonPaths(accountsDir: root.appendingPathComponent("Claude Desktop Baton/accounts"))
            try FileManager.default.createDirectory(at: baton.accountsDir, withIntermediateDirectories: true)
            store = AccountStore(paths: AppPaths(root: root.appendingPathComponent("rota")))
        }
    }

    // AC10: Baton's Desktop and CLI sign-ins come over; Baton keeps its own copies unchanged.
    @Test func batonAccountsAreImportedWithTheirCLISignInsAndBatonIsLeftAsItWas() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let first = batonFile(ClaudeFixture.b, savedAt: 1000, email: "toycrane2@example.com")
        let second = batonFile(ClaudeFixture.a, savedAt: 2000, email: "toycrane1@example.com")
        try first.write(to: f.baton.accountsDir.appendingPathComponent("\(ClaudeFixture.b).json"))
        try second.write(to: f.baton.accountsDir.appendingPathComponent("\(ClaudeFixture.a).json"))
        let cliA = try cliEntry(ClaudeFixture.a, token: "A")
        try f.batonSecrets.save(ClaudeFixture.a, cliA)

        #expect(BatonImport.accounts(f.baton).count == 2)
        let report = BatonImport.run(from: f.baton, batonSecrets: f.batonSecrets, into: f.store, secrets: f.secrets)

        #expect(report == BatonImportReport(desktop: 2, cli: 1, found: 2))
        #expect(Set(f.store.all().map(\.accountId)) == [ClaudeFixture.a, ClaudeFixture.b])
        #expect(f.store.load(ClaudeFixture.a)?.signIn.cookies.first?["expires_utc"] == .integer("13400000000000000"))
        #expect(f.secrets.load(ClaudeFixture.a) == cliA)
        #expect(f.secrets.load(ClaudeFixture.b) == nil)
        // Baton's files and Keychain items are unchanged.
        #expect(try Data(contentsOf: f.baton.accountsDir.appendingPathComponent("\(ClaudeFixture.b).json")) == first)
        #expect(try Data(contentsOf: f.baton.accountsDir.appendingPathComponent("\(ClaudeFixture.a).json")) == second)
        #expect(f.batonSecrets.keys() == [ClaudeFixture.a] && f.batonSecrets.load(ClaudeFixture.a) == cliA)
    }

    // AC10: importing again fills gaps but never replaces a newer rota copy.
    @Test func importingAgainKeepsNewerRotaCopies() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try batonFile(ClaudeFixture.a, savedAt: 1000, email: "toycrane1@example.com")
            .write(to: f.baton.accountsDir.appendingPathComponent("\(ClaudeFixture.a).json"))
        try f.batonSecrets.save(ClaudeFixture.a, try cliEntry(ClaudeFixture.a, token: "old"))
        var newer = try JSONDecoder().decode(SavedAccount.self, from: batonFile(ClaudeFixture.a, savedAt: 5000, email: "toycrane1@example.com"))
        newer.signIn.config["oauth:tokenCacheV2"] = "fresh"
        try f.store.save(newer)
        let fresh = try cliEntry(ClaudeFixture.a, token: "fresh")
        try f.secrets.save(ClaudeFixture.a, fresh)

        let report = BatonImport.run(from: f.baton, batonSecrets: f.batonSecrets, into: f.store, secrets: f.secrets)

        #expect(report == BatonImportReport(desktop: 0, cli: 0, found: 1))
        #expect(f.store.load(ClaudeFixture.a)?.signIn.config["oauth:tokenCacheV2"] == "fresh")
        #expect(f.secrets.load(ClaudeFixture.a) == fresh)
    }

    // A CLI sign-in that belongs to another account is never filed under this one.
    @Test func aMismatchedCLISignInIsNotImported() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try batonFile(ClaudeFixture.a, savedAt: 1000, email: "toycrane1@example.com")
            .write(to: f.baton.accountsDir.appendingPathComponent("\(ClaudeFixture.a).json"))
        try f.batonSecrets.save(ClaudeFixture.a, try cliEntry(ClaudeFixture.b, token: "B"))

        let report = BatonImport.run(from: f.baton, batonSecrets: f.batonSecrets, into: f.store, secrets: f.secrets)

        #expect(report.desktop == 1 && report.cli == 0)
        #expect(f.secrets.keys().isEmpty)
    }

    @Test func withoutBatonNothingIsFound() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        try FileManager.default.removeItem(at: f.baton.accountsDir)

        #expect(BatonImport.accounts(f.baton).isEmpty)
        #expect(BatonImport.run(from: f.baton, batonSecrets: f.batonSecrets, into: f.store, secrets: f.secrets).found == 0)
        #expect(f.store.all().isEmpty)
    }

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
