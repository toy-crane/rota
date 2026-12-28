import AppKit
import RotaCore

/// The command line's view of the real system. Reads run here; a switch goes to the menu bar app.
enum LiveAgent {
    static let bundleId = "com.toycrane.rota"

    static func context() -> AgentContext {
        let claude = ClaudePaths.live, paths = AppPaths.live
        let store = AccountStore(paths: paths)
        let client = UsageClient(userAgent: ClaudeKeychain.userAgent(claudeApp: LiveClaude.appURL),
                                 key: { try ClaudeKeychain.cookieKey() })
        let cli = CLIAccounts(paths: .live, credentials: SecurityCLICredentials(), saved: KeychainSecrets(), store: store)
        return AgentContext(
            claude: claude, store: store,
            usage: UsageReader(cache: UsageCache(file: paths.usageCache), client: client, claude: claude),
            environment: ProcessInfo.processInfo.environment,
            status: {
                let switcher = Switcher(claude: claude, paths: paths, store: store, app: LiveClaude())
                let preview = SessionSync.run(paths.syncLocations(claude), preview: true)
                let notes = preview.notes.isEmpty ? "" : " (기록 \(preview.notes.count)개는 그대로 둠)"
                return StatusFacts(claudeRunning: LiveClaude().isRunning,
                                   menuBarAppRunning: ControlClient.isListening(paths.controlSocket),
                                   workingSessions: switcher.workingSessions(),
                                   syncPreview: preview.summary + notes,
                                   remoteSessions: RemoteSessions.running(registry: claude.cliSessions))
            },
            requestSwitch: { request, wait in await requestSwitch(request, wait: wait, socket: paths.controlSocket) },
            cli: cli, runSignIn: { RunSignIn(account: $0, paths: paths, cli: cli) },
            keeper: { keeperFacts(paths: paths, claude: claude) })
    }

    /// `rota run …`: becomes the command it was given, so its input, output, signals and exit code are the command's.
    static func run(_ arguments: [String]) -> Never {
        let paths = AppPaths.live, store = AccountStore(paths: paths), environment = ProcessInfo.processInfo.environment
        let cli = CLIAccounts(paths: .live, credentials: SecurityCLICredentials(), saved: KeychainSecrets(), store: store)
        func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
        let context = AccountRun.Context(store: store, paths: paths, signIn: { RunSignIn(account: $0, paths: paths, cli: cli) },
                                         environment: environment)
        switch AccountRun.prepare(arguments, context) {
        case .stop(let output):
            say(output.text)
            exit(output.code)
        case .login(let signIn, let name):
            let output = AccountRun.login(signIn, name: name, paths: paths, environment: environment)
            say(output.text)
            exit(output.code)
        case .launch(let launch):
            if let notice = launch.notice { say(notice) }
            let argv = launch.arguments.map { strdup($0) } + [nil]
            let envp = launch.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
            execve(launch.executable, argv, envp)
            let reason = errno
            say("명령을 실행하지 못했습니다: \(launch.executable) (\(String(cString: strerror(reason))))")
            exit(reason == ENOENT ? 127 : 126)
        }
    }

    /// rota-keeper's files as the menu bar app last wrote them, with each process checked again.
    static func keeperFacts(paths: AppPaths, claude: ClaudePaths) -> KeeperFacts {
        let folders = RCFolderStore(file: paths.rcFolders)
        let table = LiveProcessTable()
        return KeeperFacts(
            folders: RCSupervisor.readViews(folders: folders, stateFile: paths.rcServers, table: table),
            carried: CarryOver.readSessions(stateFile: paths.rcCarried, table: table),
            state: KeeperStore(file: paths.keeper).load(),
            recentConversations: RecentActivity.conversations(projects: claude.projects))
    }

    /// Hands the switch to the menu bar app, launching it first when nothing is listening.
    static func requestSwitch(_ request: ControlRequest, wait: Bool, socket: URL) async -> Result<ControlResponse, ControlError> {
        if !ControlClient.isListening(socket) {
            guard launchApp() else { return .failure(.unreachable) }
            let deadline = Date().addingTimeInterval(20)
            while !ControlClient.isListening(socket) {
                guard Date() < deadline else { return .failure(.unreachable) }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        return await Task.detached {
            do throws(ControlError) {
                return .success(try ControlClient.send(request, socket: socket, wait: wait, timeout: 180))
            } catch {
                return .failure(error)
            }
        }.value
    }

    /// The app this command belongs to: the bundle around the executable (through the PATH link),
    /// else the installed copy.
    static var appURL: URL? {
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            if bundle.pathExtension == "app" { return bundle }
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }

    /// Launches the menu bar app in the background, as Finder would.
    static func launchApp() -> Bool {
        guard let appURL else { return false }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-g", "-a", appURL.path]
        do { try open.run() } catch { return false }
        open.waitUntilExit()
        return open.terminationStatus == 0
    }
}

/// What "명령줄 도구 설치" puts in the home folder: the `rota` link in `~/.local/bin` that puts the command on the
/// PATH, and the `rota` skill in `~/.claude/skills` that tells agents how to use it. Both point into this app.
enum CommandLineTool {
    static var link: URL {
        Home.url.appendingPathComponent(".local/bin/\(AgentCommand.commandName)")
    }

    static var skillLink: URL {
        Home.url.appendingPathComponent(".claude/skills/\(AgentCommand.commandName)")
    }

    static var target: URL? { Bundle.main.executableURL?.resolvingSymlinksInPath() }

    /// `Contents/Resources/skills/rota` of the app the executable is in.
    static var skillTarget: URL? {
        target?.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/skills/\(AgentCommand.commandName)")
    }

    static var tools: CommandLineInstall? {
        guard let target, let skillTarget else { return nil }
        return CommandLineInstall(links: [InstallLink(link: link, target: target), InstallLink(link: skillLink, target: skillTarget)])
    }

    static var isInstalled: Bool { tools?.isInstalled ?? false }

    /// Installs what is missing; a place taken by something rota did not make is left alone.
    static func install() throws {
        guard let tools else { throw RotaError("앱의 실행 파일을 찾지 못했습니다.") }
        let failures = tools.install()
        if !failures.isEmpty { throw RotaError(failures.joined(separator: "\n")) }
    }

    /// Whether the user's login shell finds commands in `~/.local/bin`; nil when the shell could not be asked.
    static func isOnPath() -> Bool? {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        shell.arguments = ["-ilc", "printf '%s' \"$PATH\""]
        let output = Pipe()
        shell.standardOutput = output
        shell.standardError = FileHandle.nullDevice
        shell.standardInput = FileHandle.nullDevice
        do { try shell.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(5)
        while shell.isRunning, Date() < deadline { usleep(50_000) }
        if shell.isRunning { shell.terminate(); return nil }
        let path = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let dir = link.deletingLastPathComponent().path
        return path.split(separator: ":").contains { ($0 as NSString).expandingTildeInPath == dir }
    }
}
