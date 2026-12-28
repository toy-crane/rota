import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b

/// docs/specs/run-on-account/spec.md. A is on the CLI; commands run on B with a stand-in `claude`.
@Suite("One command on another account", .serialized)
struct AccountRunTests {
    private let x: CLIFixture
    private let b: SavedAccount
    private let items = Locked<[String: FakeCLICredentials]>([:])
    private let now = Date()

    init() throws {
        x = try CLIFixture(signedIn: B)
        b = try x.f.saveSignedIn(email: "toycrane1@example.com")
        try x.f.signIn(A, token: "tok-A")
        try x.f.saveSignedIn(email: "toycrane@example.com")
        try x.cliSignIn(A, token: "A")
        x.cli.saveCurrent()
    }

    private func credentials(_ service: String) -> FakeCLICredentials {
        var all = items.get()
        if let found = all[service] { return found }
        let made = FakeCLICredentials()
        all[service] = made
        items.set(all)
        return made
    }

    private var signIn: RunSignIn { RunSignIn(account: b, paths: x.f.app, cli: x.cli, credentials: credentials) }
    private var home: URL { x.f.root.appendingPathComponent("home") }

    private func received(_ account: String = B, token: String = "run", days: Double = 30) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "claudeAiOauth": ["accessToken": token, "refreshToken": "rt-\(token)",
                              "refreshTokenExpiresAt": Int64((now.timeIntervalSince1970 + days * 86_400) * 1000)],
            "oauthAccount": ["accountUuid": account, "organizationUuid": ClaudeFixture.org, "emailAddress": "x@example.com"],
        ])
    }

    /// A stand-in `claude` that prints what decides the account.
    private func standInClaude() throws -> URL {
        let dir = x.f.root.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("claude")
        let script = """
        #!/bin/sh
        echo "storage=$CLAUDE_SECURESTORAGE_CONFIG_DIR"
        echo "config=$CLAUDE_CONFIG_DIR"
        echo "key=$ANTHROPIC_API_KEY token=$CLAUDE_CODE_OAUTH_TOKEN session=$CLAUDE_CODE_SESSION_ID"
        echo "args=$*"
        exit 7
        """
        #expect(FileManager.default.createFile(atPath: file.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o755]))
        return dir
    }

    private func prepare(_ arguments: [String], environment: [String: String] = [:]) throws -> AccountRun.Outcome {
        let tools = try standInClaude()
        let store = x.f.store, paths = x.f.app, signIn = signIn, home = home, now = now
        return AccountRun.prepare(arguments, AccountRun.Context(
            store: store, paths: paths, signIn: { _ in signIn },
            environment: ["PATH": "\(tools.path):/usr/bin:/bin"].merging(environment) { $1 }, home: home, now: { now }))
    }

    private func launch(_ arguments: [String], environment: [String: String] = [:]) throws -> RunLaunch {
        let outcome = try prepare(arguments, environment: environment)
        guard case .launch(let launch) = outcome else { throw RotaError("not launched: \(outcome)") }
        return launch
    }

    private func stopped(_ arguments: [String]) throws -> AgentOutput {
        let outcome = try prepare(arguments)
        guard case .stop(let output) = outcome else { throw RotaError("not stopped") }
        return output
    }

    private func run(_ launch: RunLaunch) throws -> (status: Int32, text: String) {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: launch.executable)
        process.arguments = Array(launch.arguments.dropFirst())
        process.environment = launch.environment
        process.standardOutput = out
        try process.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }

    // AC1, AC2: a program in between that drops the variables, empties the storage folder, brings its own config
    // folder and a key, as the eval runners do, still gets the chosen account.
    @Test func aProgramThatClearsTheEnvironmentStillGetsTheChosenAccount() throws {
        try signIn.save(received())
        let wrapper = "env -u CLAUDE_CONFIG_DIR CLAUDE_SECURESTORAGE_CONFIG_DIR= ANTHROPIC_API_KEY=k CLAUDE_CODE_OAUTH_TOKEN=t"

        let cleared = try run(launch(["toycrane1", "--", "/bin/sh", "-c", "\(wrapper) claude -p 'a b'"]))
        let ownConfig = try run(launch(["toycrane1", "--", "/bin/sh", "-c", "\(wrapper) CLAUDE_CONFIG_DIR=/tmp/own claude"]))

        let folder = signIn.login.path
        #expect(cleared.text == "storage=\(folder)\nconfig=\(folder)\nkey= token= session=\nargs=-p a b\n")
        #expect(ownConfig.text.contains("storage=\(folder)\nconfig=/tmp/own\n"))
    }

    // AC7 and the assumption that the launching session's variables stay behind.
    @Test func theCommandKeepsItsExitCodeAndNotTheLaunchingSession() throws {
        try signIn.save(received())
        let launch = try launch(["toycrane1", "--", "claude", "--json", "--", "x"],
                                environment: ["CLAUDE_CODE_SESSION_ID": "outer", "ANTHROPIC_BASE_URL": "http://x", "KEEP": "1"])

        let result = try run(launch)

        #expect(result.status == 7)
        #expect(result.text.contains("session=\n") && result.text.contains("args=--json -- x\n"))
        #expect(launch.environment["ANTHROPIC_BASE_URL"] == nil && launch.environment["KEEP"] == "1")
        #expect(launch.notice == nil)
    }

    // AC3
    @Test func withoutAUsableLoginNothingStarts() throws {
        let missing = try stopped(["toycrane1", "--", "claude"])
        try signIn.save(received(days: -1))
        let expired = try stopped(["toycrane1", "--", "claude"])
        try signIn.save(received())
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["accountUuid": A, "organizationUuid": ClaudeFixture.org]])
            .write(to: signIn.login.globalConfig)
        let other = try stopped(["toycrane1", "--", "claude"])

        #expect(missing.code == 2 && missing.text.contains("로그인이 없어") && missing.text.contains("run toycrane1@example.com --login"))
        #expect(expired.code == 2 && expired.text.contains("만료돼"))
        #expect(other.code == 2)
    }

    // AC4
    @Test func aLoginAboutToEndIsSaidAndTheCommandStillRuns() throws {
        try signIn.save(received(days: 3))
        #expect(try launch(["toycrane1", "--", "claude"]).notice?.contains("3일 뒤") == true)
    }

    // AC5, AC6
    @Test func aLoginIsKeptOnlyForItsAccountAndTheCLIStaysAsItWas() throws {
        let item = x.credentials.item.get(), config = try Data(contentsOf: x.paths.globalConfig), saved = x.secrets.items.get()
        try signIn.save(received(token: "first"))

        #expect(throws: RotaError.self) { try signIn.save(received(A, token: "wrong")) }
        let kept = try #require(credentials(signIn.login.keychainService).item.get())
        #expect(String(decoding: kept, as: UTF8.self).contains("rt-first"))
        try signIn.save(received(token: "second"))
        let renewed = try #require(credentials(signIn.login.keychainService).item.get())
        #expect(String(decoding: renewed, as: UTF8.self).contains("rt-second"))

        #expect(x.credentials.item.get() == item && x.secrets.items.get() == saved)
        #expect(try Data(contentsOf: x.paths.globalConfig) == config)
    }

    // AC8
    @Test func thePersonsSettingsAreReadAndTheConversationsStayApart() throws {
        try signIn.save(received())
        let claude = home.appendingPathComponent(".claude")
        try Data("rules".utf8).write(to: claude.appendingPathComponent("CLAUDE.md"))
        try FileManager.default.createDirectory(at: claude.appendingPathComponent("projects"), withIntermediateDirectories: true)

        _ = try launch(["toycrane1", "--", "claude"])
        _ = try launch(["toycrane1", "--", "claude"])

        let folder = signIn.login.dir
        #expect(try String(contentsOf: folder.appendingPathComponent("CLAUDE.md"), encoding: .utf8) == "rules")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("projects").path))
    }

    // AC10
    @Test func removingTheAccountRemovesTheLoginButNotThePersonsSettings() throws {
        try signIn.save(received())
        let rules = home.appendingPathComponent(".claude/CLAUDE.md")
        try Data("rules".utf8).write(to: rules)
        _ = try launch(["toycrane1", "--", "claude"])

        signIn.remove()

        #expect(credentials(signIn.login.keychainService).item.get() == nil)
        #expect(try stopped(["toycrane1", "--", "claude"]).code == 2)
        #expect(FileManager.default.fileExists(atPath: rules.path))
    }

    // A run inside a run: the inner account's `claude` starts the real one, not the outer account's script.
    @Test func aRunInsideARunDoesNotGoThroughTheOuterAccount() throws {
        try signIn.save(received())
        let outer = x.f.app.runDir.appendingPathComponent("\(A)/bin")
        try FileManager.default.createDirectory(at: outer, withIntermediateDirectories: true)
        try Data().write(to: outer.appendingPathComponent("claude"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: outer.appendingPathComponent("claude").path)
        let tools = x.f.root.appendingPathComponent("tools").path

        let result = try launch(["toycrane1", "--", "claude"], environment: ["PATH": "\(outer.path):\(tools):/usr/bin:/bin"])

        #expect(result.environment["PATH"]?.contains(outer.path) == false)
        #expect(try run(result).status == 7)
    }

    // AC2: settings Claude Code reads after the script has run.
    @Test func settingsThatBringAnotherCredentialStopTheCommand() throws {
        try signIn.save(received())
        let settings = home.appendingPathComponent(".claude/settings.json")
        for body in [#"{"apiKeyHelper":"x"}"#, #"{"env":{"ANTHROPIC_API_KEY":"x"}}"#] {
            try Data(body.utf8).write(to: settings)
            #expect(try stopped(["toycrane1", "--", "claude"]).code == 2)
        }
        try Data(#"{"env":{"OTHER":"x"}}"#.utf8).write(to: settings)
        #expect(try launch(["toycrane1", "--", "claude"]).executable.hasSuffix("/bin/claude"))
    }

    // A login that could not be put in place never leaves another account's under this account's name.
    @Test func aFailedRenewalDoesNotKeepAnotherAccountsLogin() throws {
        try signIn.save(received())
        try JSONSerialization.data(withJSONObject: ["oauthAccount": ["accountUuid": A, "organizationUuid": ClaudeFixture.org]])
            .write(to: signIn.login.globalConfig)
        try FileManager.default.createDirectory(at: CLIPaths(configHome: signIn.login.dir, globalConfig: signIn.login.globalConfig).refreshLock,
                                                withIntermediateDirectories: true)

        #expect(throws: RotaError.self) { try signIn.save(received(token: "late")) }

        #expect(try stopped(["toycrane1", "--", "claude"]).code == 2)
    }

    // Signing in from inside a run must reach the real Claude Code, not the script tied to the outer account.
    @Test func claudeIsFoundPastTheScriptsOfARun() {
        let home = URL(fileURLWithPath: "/Users/me")
        let found = ClaudeCodeLocator.find(home: home, environment: ["PATH": "\(AppPaths(home: home).runDir.path)/x/bin:/opt/tools"],
                                           isExecutable: { _ in true })
        #expect(found?.path == "/opt/tools/claude")
    }

    @Test func wrongUseIsSaidWithoutStartingAnything() throws {
        try signIn.save(received())
        #expect(try stopped(["toycrane1"]).code == 1)
        #expect(try stopped(["toycrane1", "--"]).code == 1)
        #expect(try stopped(["--", "claude"]).code == 1)
        #expect(try stopped(["toycrane1", "claude"]).code == 1)
        #expect(try stopped(["toycrane1", "--login", "--", "claude"]).code == 1)
        #expect(try stopped(["nobody", "--", "claude"]).text.contains("toycrane1@example.com"))
        #expect(try stopped(["toycrane1", "--", "no-such-command"]).code == 127)
    }

    // AC9
    @Test func accountsShowsTheRunLogin() async throws {
        try signIn.save(received(days: 3))
        let signIn = signIn, now = now, paths = x.f.app, cli = x.cli
        let context = AgentContext(
            claude: x.f.claude, store: x.f.store,
            usage: UsageReader(cache: UsageCache(file: x.f.app.usageCache), client: UsageClient(userAgent: "t", key: { Data() }), claude: x.f.claude),
            environment: [:], now: { now },
            status: { StatusFacts(claudeRunning: false, menuBarAppRunning: false, workingSessions: 0, syncPreview: "") },
            requestSwitch: { _, _ in .failure(.unreachable) }, cli: x.cli,
            runSignIn: { $0.accountId == B ? signIn : RunSignIn(account: $0, paths: paths, cli: cli, credentials: { _ in FakeCLICredentials() }) })

        let text = await AgentCommand.run(["accounts"], context).text.split(separator: "\n")
        let body = await AgentCommand.run(["accounts", "--json"], context).text
        let rows = (try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["accounts"] as? [[String: Any]] ?? []

        #expect(text.first { $0.contains(B) }?.contains("실행용 로그인 3일 남음") == true)
        #expect(text.first { $0.contains(A) }?.contains("실행용") == false)
        #expect(rows.map { ($0["runSignIn"] as? [String: Any])?["state"] as? String } == ["missing", "expiring"])
    }
}
