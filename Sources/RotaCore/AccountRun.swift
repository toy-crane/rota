import Foundation

/// One account's own Claude Code config folder and login for `rota run` (docs/specs/run-on-account/spec.md).
/// Apart from the CLI sign-in on this Mac: neither the default Keychain item nor `~/.claude.json` is written here.
public struct RunSignIn: Sendable {
    public let account: SavedAccount
    let base: URL
    let login: TemporaryCLIConfig
    let credentials: CLICredentialStore
    private let cli: CLIAccounts

    public init(account: SavedAccount, paths: AppPaths, cli: CLIAccounts,
                credentials: (_ service: String) -> CLICredentialStore = { SecurityCLICredentials(service: $0) }) {
        self.account = account
        base = paths.runDir.appendingPathComponent(account.accountId)
        login = TemporaryCLIConfig(dir: base.appendingPathComponent("config", isDirectory: false))
        self.credentials = credentials(login.keychainService)
        self.cli = CLIAccounts(paths: CLIPaths(configHome: login.dir, globalConfig: login.globalConfig),
                               credentials: self.credentials, saved: cli.saved, store: cli.store, lockTimeout: cli.lockTimeout)
    }

    /// The folder's login when it is this account's, and when it ends.
    /// A Keychain that cannot be read throws, so it is not taken for a missing login.
    public func state(now: Date) throws -> (state: CLISignInState, endsAt: Date?) {
        guard cli.current().identity == account.identity, let item = try credentials.read(),
              let parsed = (try? JSONSerialization.jsonObject(with: item)) as? [String: Any],
              let oauth = parsed[CLIAccounts.loginKey] as? [String: Any], !oauth.isEmpty else { return (.missing, nil) }
        let end = CLISignIn.expiresAt(item)
        let signIns = CLISignIns(saved: [account.accountId], expiries: end.map { [account.accountId: $0] } ?? [:])
        return (signIns.state(of: account.accountId, now: now), end)
    }

    /// Puts a sign-in received for this account in the folder, in place of an earlier one.
    public func save(_ received: Data) throws {
        guard let entry = CLISignInEntry(data: received), entry.identity == account.identity else {
            throw RotaError("받은 로그인이 이 계정의 것이 아닙니다.")
        }
        try FileManager.default.createDirectory(at: login.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if cli.current().identity != account.identity {
            // Another account's login must not stay under this account's name if the steps below fail.
            try credentials.delete()
            try writePrivate(JSONSerialization.data(withJSONObject: ["hasCompletedOnboarding": true, CLIAccounts.accountKey: entry.account]),
                             to: login.globalConfig)
        }
        try cli.putInPlaceIfCurrent(entry)
    }

    /// Removes the login. The conversations in the folder stay, as those in `~/.claude` do when an account is removed.
    public func remove() {
        guard FileManager.default.fileExists(atPath: base.path) else { return }
        try? credentials.delete()
        for file in [login.globalConfig, login.plaintextCredentials] { try? FileManager.default.removeItem(at: file) }
    }

    /// What in the person's own settings Claude Code would use before the folder's login, or nil.
    static func otherCredential(inSettingsOf home: URL) -> String? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(".claude/settings.json")),
              let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if settings["apiKeyHelper"] != nil { return "apiKeyHelper" }
        let env = settings["env"] as? [String: Any] ?? [:]
        return otherCredentials.first { env[$0] != nil }
    }

    /// The person's own Claude Code settings the folder points at. `projects` stays apart, so work done through
    /// `rota run` does not count as a working session that holds off a switch.
    static let linked = ["CLAUDE.md", "settings.json", "skills", "agents", "commands", "plugins", "output-styles", "rules", "hooks"]

    /// Links those settings and writes the `claude` that stands first on the command's PATH. That script, not only the
    /// environment, chooses the account: programs in between, such as eval runners, drop `CLAUDE*` variables.
    func prepare(claude: URL, home: URL) throws -> URL {
        let fm = FileManager.default
        for name in Self.linked {
            let source = home.appendingPathComponent(".claude/\(name)"), link = login.dir.appendingPathComponent(name)
            guard fm.fileExists(atPath: source.path), (try? fm.attributesOfItem(atPath: link.path)) == nil else { continue }
            // Another `rota run` starting at the same time may have made it first.
            try? fm.createSymbolicLink(at: link, withDestinationURL: source)
        }
        let bin = base.appendingPathComponent("bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let script = """
        #!/bin/sh
        # Written by `rota run`: Claude Code on one account's own login.
        export CLAUDE_SECURESTORAGE_CONFIG_DIR=\(Self.quoted(login.path))
        [ -n "${CLAUDE_CONFIG_DIR:-}" ] || export CLAUDE_CONFIG_DIR=\(Self.quoted(login.path))
        unset \(Self.otherCredentials.joined(separator: " "))
        exec \(Self.quoted(claude.path)) "$@"

        """
        // Renamed into place whole and executable: another run may be starting it now.
        let temp = bin.appendingPathComponent(".claude-\(UUID().uuidString)"), shim = bin.appendingPathComponent("claude")
        guard fm.createFile(atPath: temp.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700]),
              rename(temp.path, shim.path) == 0 else {
            try? fm.removeItem(at: temp)
            throw RotaError("실행용 claude 명령을 만들지 못했습니다.")
        }
        return bin
    }

    /// What Claude Code would use before the folder's login.
    static let otherCredentials = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_PROFILE", "CLAUDE_CODE_OAUTH_TOKEN",
                                   "CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX",
                                   "CLAUDE_CODE_USE_FOUNDRY"]

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
}

/// What `rota run` replaces itself with.
public struct RunLaunch: Equatable, Sendable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    /// Said on stderr before the command starts.
    public var notice: String?
}

/// `rota run <account> -- <command>` and `rota run <account> --login`.
public enum AccountRun {
    public enum Outcome: Sendable {
        case stop(AgentOutput)
        case launch(RunLaunch)
        case login(RunSignIn, name: String)
    }

    public struct Context: Sendable {
        public var store: AccountStore
        public var paths: AppPaths
        public var signIn: @Sendable (SavedAccount) -> RunSignIn
        public var environment: [String: String]
        public var home: URL
        public var now: @Sendable () -> Date

        public init(store: AccountStore, paths: AppPaths, signIn: @escaping @Sendable (SavedAccount) -> RunSignIn,
                    environment: [String: String], home: URL = Home.url, now: @escaping @Sendable () -> Date = { Date() }) {
            self.store = store; self.paths = paths; self.signIn = signIn
            self.environment = environment; self.home = home; self.now = now
        }
    }

    static let commandNotFound: Int32 = 127
    static let usage = "`\(AgentCommand.commandName) run <계정> -- <명령>`이나 `\(AgentCommand.commandName) run <계정> --login`으로 적어 주세요."

    /// `arguments` follow the word `run`. Everything after the first `--` is the command's, untouched.
    public static func prepare(_ arguments: [String], _ context: Context) -> Outcome {
        func stop(_ message: String, _ code: Int32 = AgentCommand.Exit.error) -> Outcome { .stop(AgentOutput(text: message, code: code)) }
        let split = arguments.firstIndex(of: "--")
        var own = Array(arguments[..<(split ?? arguments.endIndex)])
        let command = split.map { Array(arguments[($0 + 1)...]) } ?? []
        let login = own.contains("--login")
        own.removeAll { $0 == "--login" }
        if let option = own.first(where: { $0.hasPrefix("-") }) { return stop("모르는 옵션입니다: \(option). \(usage)") }
        guard !own.isEmpty, login == command.isEmpty else { return stop(usage) }

        let accounts = context.store.all()
        let account: SavedAccount
        switch AccountMatch.find(own.joined(separator: " "), in: accounts) {
        case .found(let found): account = found
        case .notFound(let candidates), .ambiguous(let candidates):
            return stop((["\"\(own.joined(separator: " "))\"에 맞는 저장된 계정을 하나로 정하지 못했습니다.", "저장된 계정:"]
                + candidates.map { "  \($0)" }).joined(separator: "\n"))
        }
        let name = displayNames(accounts)[account.accountId] ?? account.accountId
        let signIn = context.signIn(account)
        if login { return .login(signIn, name: name) }

        let again = "`\(AgentCommand.commandName) run \(account.email ?? account.accountId) --login`으로 로그인해 주세요."
        var notice: String?
        do {
            switch try signIn.state(now: context.now()).state {
            case .ok: break
            case .expiring(let at, let days):
                notice = "\(AgentCommand.commandName): \(name)의 실행용 로그인이 \(days == 0 ? "오늘" : "\(days)일 뒤(\(UsageText.day(at)))") 만료됩니다. \(again)"
            case .expired(let at):
                return stop("\(name)의 실행용 로그인이 \(UsageText.day(at))에 만료돼 명령을 시작하지 않았습니다.\n\(again)", AgentCommand.Exit.refused)
            case .missing:
                return stop("\(name)의 실행용 로그인이 없어 명령을 시작하지 않았습니다.\n\(again)", AgentCommand.Exit.refused)
            }
        } catch {
            return stop("\(name)의 실행용 로그인을 읽지 못해 명령을 시작하지 않았습니다: \(error.localizedDescription)", AgentCommand.Exit.refused)
        }

        if let other = RunSignIn.otherCredential(inSettingsOf: context.home) {
            return stop("~/.claude/settings.json의 \(other)가 실행용 로그인보다 먼저 쓰여 명령을 시작하지 않았습니다.", AgentCommand.Exit.refused)
        }

        // A run started inside another one leaves the outer account's `claude` behind.
        let outer = context.paths.runDir.path + "/"
        var environment = context.environment.filter { !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC") }
        let path = (environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map(String.init).filter { !$0.hasPrefix(outer) }
        environment["PATH"] = path.joined(separator: ":")
        let standIn = environment["ROTA_CLAUDE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        guard let claude = standIn ?? ClaudeCodeLocator.find(home: context.home, environment: environment) else {
            return stop("claude 명령을 찾지 못했습니다. Claude Code를 설치한 뒤 다시 시도해 주세요.")
        }
        do {
            let bin = try signIn.prepare(claude: claude, home: context.home)
            environment["PATH"] = ([bin.path] + path).joined(separator: ":")
        } catch { return stop(error.localizedDescription) }
        // For a `claude` started by its full path, which the script on the PATH does not see.
        environment["CLAUDE_CONFIG_DIR"] = signIn.login.path
        environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = signIn.login.path

        guard let executable = find(command[0], path: environment["PATH"]!) else {
            return stop("명령을 찾지 못했습니다: \(command[0])", commandNotFound)
        }
        return .launch(RunLaunch(executable: executable, arguments: command, environment: environment, notice: notice))
    }

    static func find(_ command: String, path: String) -> String? {
        if command.contains("/") { return command }
        return path.split(separator: ":").map { "\($0)/\(command)" }.first { candidate in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: candidate, isDirectory: &isFolder) && !isFolder.boolValue
                && FileManager.default.isExecutableFile(atPath: candidate)
        }
    }

    /// Runs `claude auth login` on this terminal in a temporary folder and keeps the result only when it belongs to
    /// the account, so a sign-in given up or given to another account leaves the earlier one working.
    public static func login(_ signIn: RunSignIn, name: String, paths: AppPaths, environment: [String: String],
                             credentials: (_ service: String) -> CLICredentialStore = { SecurityCLICredentials(service: $0) }) -> AgentOutput {
        let standIn = environment["ROTA_CLAUDE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let clean = environment.filter { !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC") }
        guard let claude = standIn ?? ClaudeCodeLocator.find(environment: clean) else {
            return AgentOutput(text: "claude 명령을 찾지 못했습니다. Claude Code를 설치한 뒤 다시 시도해 주세요.", code: AgentCommand.Exit.error)
        }
        do {
            let folder = try TemporaryCLIConfig.make(in: paths.cliSignInDir)
            let received = credentials(folder.keychainService)
            defer { folder.remove(credentials: received) }
            let arguments = [claude.path] + TemporaryCLIConfig.loginArguments(email: signIn.account.email)
            guard try runOnThisTerminal(arguments, environment: folder.environment(base: clean), folder: folder.dir) == 0 else {
                return AgentOutput(text: "로그인을 받지 못했습니다. 그전의 실행용 로그인은 그대로입니다.", code: AgentCommand.Exit.error)
            }
            try signIn.save(folder.harvest(credentials: received, expected: signIn.account))
            return AgentOutput(text: "\(name)의 실행용 로그인을 저장했습니다. 이 맥의 CLI 로그인은 그대로입니다.", code: AgentCommand.Exit.success)
        } catch {
            return AgentOutput(text: error.localizedDescription, code: AgentCommand.Exit.error)
        }
    }

    /// Starts a program in this process's own group and waits for it. Foundation's `Process` would give it a new group,
    /// which a terminal stops as a background job once it reads the pasted code.
    static func runOnThisTerminal(_ arguments: [String], environment: [String: String], folder: URL) throws -> Int32 {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addchdir_np(&actions, folder.path)
        let argv = arguments.map { strdup($0) } + [nil], envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        guard posix_spawn(&pid, arguments[0], &actions, nil, argv, envp) == 0 else {
            throw RotaError("claude 명령을 실행하지 못했습니다.")
        }
        // Ctrl-C ends the sign-in; this process stays to remove the temporary folder and its login.
        let previous = signal(SIGINT, SIG_IGN)
        defer { signal(SIGINT, previous) }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 { guard errno == EINTR else { return 1 } }
        return status
    }
}
