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
                                   batonRunning: BatonApp.isRunning,
                                   syncPreview: preview.summary + notes,
                                   remoteSessions: RemoteSessions.running(registry: claude.cliSessions))
            },
            requestSwitch: { request, wait in await requestSwitch(request, wait: wait, socket: paths.controlSocket) },
            cli: CLIAccounts(paths: .live, credentials: SecurityCLICredentials(), saved: KeychainSecrets(), store: store),
            keeper: { keeperFacts(paths: paths, claude: claude) })
    }

    /// rota-keeper's files as the menu bar app last wrote them, with each process checked again.
    static func keeperFacts(paths: AppPaths, claude: ClaudePaths) -> KeeperFacts {
        let folders = RCFolderStore(file: paths.rcFolders)
        let table = LiveProcessTable()
        let listed = Set(folders.all().map(\.path))
        return KeeperFacts(
            folders: RCSupervisor.readViews(folders: folders, stateFile: paths.rcServers, table: table),
            candidates: GitRepository.candidates(in: Home.url.appendingPathComponent("code")).filter { !listed.contains(Paths.canonical($0)) },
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

/// The `rota` link in `~/.local/bin` that puts the command on the PATH.
enum CommandLineTool {
    enum State: Equatable { case installed, missing, broken, occupied }

    static var link: URL {
        Home.url.appendingPathComponent(".local/bin/\(AgentCommand.commandName)")
    }

    static var target: URL? { Bundle.main.executableURL?.resolvingSymlinksInPath() }

    static var state: State {
        let fm = FileManager.default
        if let destination = try? fm.destinationOfSymbolicLink(atPath: link.path) {
            let resolved = URL(fileURLWithPath: destination, relativeTo: link.deletingLastPathComponent()).resolvingSymlinksInPath()
            return resolved.path == target?.path && fm.isExecutableFile(atPath: resolved.path) ? .installed : .broken
        }
        return fm.fileExists(atPath: link.path) ? .occupied : .missing
    }

    /// Creates the link; replaces a link that points elsewhere, never a real file.
    static func install() throws {
        guard let target else { throw RotaError("앱의 실행 파일을 찾지 못했습니다.") }
        let fm = FileManager.default
        switch state {
        case .installed: return
        case .occupied: throw RotaError("~/.local/bin/\(AgentCommand.commandName)에 다른 파일이 있어 그대로 두었습니다.")
        case .broken: try fm.removeItem(at: link)
        case .missing: break
        }
        try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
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

/// Claude Desktop Baton, which rota replaces and must not run beside (docs/decisions/product-scope.md).
enum BatonApp {
    static let bundleId = "com.toycrane.claude-desktop-baton"

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).filter { !$0.isTerminated }.isEmpty
    }
}
