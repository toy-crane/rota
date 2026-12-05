import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b

@Suite("CLI sign-in received in a temporary config folder", .serialized)
struct CLILoginTests {

    /// A temporary folder as `claude auth login` leaves it: `.claude.json` with `oauthAccount`, and the
    /// login in the folder's own Keychain item (stood in for by `credentials`).
    private func signedInFolder(_ x: CLIFixture, as account: String, email: String = "toycrane2@example.com")
        throws -> (TemporaryCLIConfig, FakeCLICredentials) {
        let folder = try TemporaryCLIConfig.make(in: x.f.app.cliSignInDir)
        try JSONSerialization.data(withJSONObject: [
            "oauthAccount": ["accountUuid": account, "organizationUuid": ClaudeFixture.org, "emailAddress": email],
            "numStartups": 0,
        ]).write(to: folder.globalConfig)
        let credentials = FakeCLICredentials()
        credentials.item.set(try JSONSerialization.data(withJSONObject: [
            "claudeAiOauth": ["accessToken": "cli-new", "refreshToken": "rt-new", "expiresAt": 1],
            "mcpOAuth": ["server|1": ["accessToken": "mcp-temp"]],
        ]))
        return (folder, credentials)
    }

    // cli-sign-in decision: Claude Code's Keychain name for a CLAUDE_CONFIG_DIR folder.
    @Test func theFolderNamesItsKeychainItemAsClaudeCodeDoes() {
        let folder = TemporaryCLIConfig(dir: URL(fileURLWithPath: "/tmp/rota-cli/abc"))
        #expect(folder.keychainService == "Claude Code-credentials-d84b29b8")
        #expect(folder.globalConfig.path == "/tmp/rota-cli/abc/.claude.json")
    }

    // AC7: the sign-in runs only against the temporary folder, never another credential.
    @Test func theSignInRunsAgainstTheTemporaryFolderOnly() {
        let folder = TemporaryCLIConfig(dir: URL(fileURLWithPath: "/tmp/rota-cli/abc"))
        let env = folder.environment(base: ["PATH": "/usr/bin", "CLAUDE_CONFIG_DIR": "/Users/me/.claude-work",
                                            "CLAUDE_CODE_OAUTH_TOKEN": "x", "ANTHROPIC_API_KEY": "k",
                                            "CLAUDE_CODE_ENTRYPOINT": "claude-desktop"])

        #expect(env["CLAUDE_CONFIG_DIR"] == "/tmp/rota-cli/abc")
        #expect(env["CLAUDE_SECURESTORAGE_CONFIG_DIR"] == "/tmp/rota-cli/abc")
        #expect(env["CLAUDE_CODE_OAUTH_TOKEN"] == nil && env["ANTHROPIC_API_KEY"] == nil && env["CLAUDE_CODE_ENTRYPOINT"] == nil)
        #expect(env["PATH"] == "/usr/bin")
        #expect(TemporaryCLIConfig.loginArguments(email: "toycrane2@example.com")
                == ["auth", "login", "--claudeai", "--email", "toycrane2@example.com"])
        #expect(TemporaryCLIConfig.loginArguments(email: nil) == ["auth", "login", "--claudeai"])
    }

    // AC8: the address and the code prompt are read from the output, terminal hyperlinks and all.
    @Test func theOutputGivesTheAddressAndAsksForACode() {
        let url = "https://claude.com/cai/oauth/authorize?code=true&client_id=x&login_hint=toycrane2%40example.com&state=s"
        let output = "Opening browser to sign in…\nIf the browser didn't open, visit:\n\u{1B}]8;;\(url)\u{07}\(url)\u{1B}]8;;\u{07}\nPaste code here if prompted > "

        #expect(CLILoginOutput.signInURL(in: output)?.absoluteString == url)
        #expect(CLILoginOutput.asksForCode(output))
        #expect(CLILoginOutput.signInURL(in: "Opening browser to sign in…\n") == nil)
        #expect(CLILoginOutput.failure(in: "\nCouldn't log in: Request failed with status code 400\n") == "Request failed with status code 400")
        #expect(CLILoginOutput.failure(in: "Login successful.\n") == nil)
        #expect(CLILoginOutput.codeLine("  abc#def \n") == "abc#def\n")
        #expect(CLILoginOutput.codeLine("   ") == nil)
        #expect(CLILoginOutput.codeLine("abc\ndef") == nil)
    }

    // AC7: the received login is kept for its account; the CLI sign-in in use is not touched.
    @Test func aReceivedSignInIsSavedForItsAccountAndTheCLIInUseIsUntouched() throws {
        let (x, _, b) = try CLIFixture.twoAccountsWithCLI()
        x.cli.forget(B)
        let defaultItem = x.credentials.item.get()
        let defaultConfig = try Data(contentsOf: x.paths.globalConfig)
        let (folder, credentials) = try signedInFolder(x, as: B)

        let data = try folder.harvest(credentials: credentials, expected: b)
        try x.cli.saveReceived(B, data)
        folder.remove(credentials: credentials)

        #expect(x.cli.hasSavedSignIn(B))
        let saved = try #require(JSONSerialization.jsonObject(with: x.secrets.load(B) ?? Data()) as? [String: Any])
        #expect(Set(saved.keys) == ["claudeAiOauth", "oauthAccount"])
        #expect((saved["claudeAiOauth"] as? [String: Any])?["refreshToken"] as? String == "rt-new")
        #expect(x.credentials.item.get() == defaultItem)
        #expect(try Data(contentsOf: x.paths.globalConfig) == defaultConfig)
        #expect(credentials.item.get() == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.dir.path))
    }

    // AC9 → AC5: an account given its CLI sign-in this way moves the CLI at the next switch.
    @Test func aSwitchThenMovesTheCLIToThatAccount() async throws {
        let (x, _, b) = try CLIFixture.twoAccountsWithCLI()
        x.cli.forget(B)
        let (folder, credentials) = try signedInFolder(x, as: B)
        try x.cli.saveReceived(B, try folder.harvest(credentials: credentials, expected: b))

        let result = await x.switcher.switchTo(b)

        #expect(result.error == nil)
        #expect(result.cli == .moved)
        #expect(x.cliAccount == B)
        #expect(x.cliRefreshToken == "rt-new")
    }

    // Signing in to another account in the browser is refused, and nothing is saved.
    @Test func aSignInToAnotherAccountIsRefused() throws {
        let (x, _, b) = try CLIFixture.twoAccountsWithCLI()
        x.cli.forget(B)
        let (folder, credentials) = try signedInFolder(x, as: A, email: "toycrane1@example.com")

        #expect(throws: RotaError.self) { try folder.harvest(credentials: credentials, expected: b) }
        do { _ = try folder.harvest(credentials: credentials, expected: b) } catch let error as RotaError {
            #expect(error.message.contains("toycrane1@example.com"))
        }
        #expect(!x.cli.hasSavedSignIn(B))
        #expect(throws: RotaError.self) { try x.cli.saveReceived(B, Data(#"{"claudeAiOauth":{},"oauthAccount":{"accountUuid":"\#(A)","organizationUuid":"\#(ClaudeFixture.org)"}}"#.utf8)) }
    }

    // When Claude Code could not use the Keychain it writes the login to the folder instead.
    @Test func aLoginWrittenToTheFolderIsFoundToo() throws {
        let (x, _, b) = try CLIFixture.twoAccountsWithCLI()
        let (folder, keychain) = try signedInFolder(x, as: B)
        try keychain.item.get()!.write(to: folder.plaintextCredentials)
        keychain.item.set(nil)

        let data = try folder.harvest(credentials: keychain, expected: b)

        #expect(CLISignInEntry(data: data)?.identity == b.identity)
        folder.remove(credentials: keychain)
        #expect(!FileManager.default.fileExists(atPath: folder.plaintextCredentials.path))
    }

    @Test func aFolderWithoutALoginSaysSo() throws {
        let (x, _, b) = try CLIFixture.twoAccountsWithCLI()
        let folder = try TemporaryCLIConfig.make(in: x.f.app.cliSignInDir)
        #expect(throws: RotaError.self) { try folder.harvest(credentials: FakeCLICredentials(), expected: b) }
    }

    @Test func theClaudeCommandIsFoundWhereClaudeCodeInstallsIt() {
        let home = URL(fileURLWithPath: "/Users/me")
        let found = ClaudeCodeLocator.find(home: home, environment: ["PATH": "/usr/bin:/bin"]) {
            $0 == "/Users/me/.local/bin/claude"
        }
        #expect(found?.path == "/Users/me/.local/bin/claude")
        #expect(ClaudeCodeLocator.find(home: home, environment: [:]) { _ in false } == nil)
        #expect(ClaudeCodeLocator.find(home: home, environment: ["PATH": "/opt/x"]) { $0 == "/opt/x/claude" }?.path == "/opt/x/claude")
    }
}
