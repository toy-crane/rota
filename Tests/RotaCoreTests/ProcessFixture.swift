import Darwin
import Foundation
@testable import RotaCore

/// A process table and launcher held in memory: launched processes appear in the table until a test ends them.
final class FakeProcesses: ProcessTable, ProcessLauncher, @unchecked Sendable {
    private let lock = NSLock()
    private var table: [Int32: ProcessEntry] = [:]
    private(set) var launched: [LaunchSpec] = []
    private(set) var signals: [(pid: Int32, signal: Int32)] = []
    private var nextPid: Int32 = 5000
    /// Signals that end the process at once.
    var signalsEnd: Set<Int32> = [SIGINT, SIGTERM, SIGKILL]

    func snapshot() -> [ProcessEntry] { lock.lock(); defer { lock.unlock() }; return Array(table.values) }
    func entry(_ pid: Int32) -> ProcessEntry? { lock.lock(); defer { lock.unlock() }; return table[pid] }

    func launch(_ spec: LaunchSpec) throws -> (pid: Int32, startTime: Double) {
        lock.lock(); defer { lock.unlock() }
        nextPid += 1
        let start = Double(nextPid)
        table[nextPid] = ProcessEntry(pid: nextPid, ppid: 1, startTime: start, arguments: spec.arguments,
                                      markers: spec.environment.filter { $0.key.hasPrefix("ROTA_RC_") }, cwd: spec.directory.path)
        launched.append(spec)
        try? FileManager.default.createDirectory(at: spec.log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data().write(to: spec.log)
        return (nextPid, start)
    }

    func signal(_ pid: Int32, startTime: Double, _ signal: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let entry = table[pid], entry.isSame(as: (pid, startTime)), entry.isRotas else { return false }
        signals.append((pid, signal))
        // A server that stops ends the sessions it runs.
        if signalsEnd.contains(signal) { table[pid] = nil; table = table.filter { $0.value.ppid != pid } }
        return true
    }

    func reap(_ pids: Set<Int32>) {}

    /// A process that rota did not start.
    @discardableResult
    func add(arguments: [String], cwd: String?, ppid: Int32 = 1, markers: [String: String] = [:]) -> ProcessEntry {
        lock.lock(); defer { lock.unlock() }
        nextPid += 1
        let entry = ProcessEntry(pid: nextPid, ppid: ppid, startTime: Double(nextPid), arguments: arguments, markers: markers, cwd: cwd)
        table[nextPid] = entry
        return entry
    }

    /// Ends a process, leaving `output` as the last thing it printed.
    func end(_ pid: Int32, output: String = "") {
        lock.lock()
        let spec = launched.last { spec in table[pid]?.arguments == spec.arguments && table[pid]?.cwd == spec.directory.path }
        table[pid] = nil
        lock.unlock()
        if let spec { try? Data(output.utf8).write(to: spec.log) }
    }

    func write(output: String, to spec: LaunchSpec) { try? Data(output.utf8).write(to: spec.log) }

    var launchCount: Int { lock.lock(); defer { lock.unlock() }; return launched.count }
}

/// A home folder with `~/code` repositories, `~/.claude.json`, and rota's files, all temporary.
final class KeeperFixture: @unchecked Sendable {
    let root: URL
    let home: URL
    let code: URL
    let app: AppPaths
    let globalConfig: URL
    let processes = FakeProcesses()
    var cliAccount: String? = "aaaaaaaa-0000-4000-8000-000000000001"

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rota-keeper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        home = URL(fileURLWithPath: Paths.canonical(root)).appendingPathComponent("home")
        code = home.appendingPathComponent("code")
        app = AppPaths(root: home.appendingPathComponent("Library/Application Support/rota"))
        globalConfig = home.appendingPathComponent(".claude.json")
        try FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
        try writeConfig(["remoteDialogSeen": true, "oauthAccount": ["accountUuid": cliAccount!, "organizationUuid": ClaudeFixture.org]])
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func repo(_ name: String) throws -> URL {
        let url = code.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try trust(url.path)
        return url
    }

    func folder(_ name: String) throws -> URL {
        let url = code.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func writeConfig(_ object: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: object).write(to: globalConfig)
    }

    func config() -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(contentsOf: globalConfig))) as? [String: Any] ?? [:]
    }

    func trust(_ path: String, _ on: Bool = true) throws {
        var config = config()
        var projects = config["projects"] as? [String: Any] ?? [:]
        projects[path] = ["hasTrustDialogAccepted": on]
        config["projects"] = projects
        try writeConfig(config)
    }

    var timing: RCServerTiming {
        var t = RCServerTiming()
        t.initialDelay = 10; t.maxDelay = 300; t.healthyAfter = 120; t.readyAfter = 20; t.stopGrace = 10; t.killAfter = 30
        return t
    }

    lazy var folders = RCFolderStore(file: app.rcFolders)

    func supervisor(table: ProcessTable? = nil, launcher: ProcessLauncher? = nil, claude: URL? = URL(fileURLWithPath: "/fake/bin/claude"),
                    timing: RCServerTiming? = nil) -> RCSupervisor {
        return RCSupervisor(folders: RCFolderStore(file: app.rcFolders), stateFile: app.rcServers, logDir: app.rcLogs,
                            table: table ?? processes, launcher: launcher ?? processes,
                            answers: ClaudeCodeAnswers(globalConfig: globalConfig, home: home), timing: timing ?? self.timing,
                            claude: { claude }, environment: { ["PATH": "/usr/bin:/bin"] }, cliAccount: { [unowned self] in self.cliAccount })
    }

    /// rota's live servers in the fake table, by folder.
    func servers() -> [ProcessEntry] {
        processes.snapshot().filter { $0.isRemoteControlServer && $0.isRotas }
    }
}

/// A real `claude` stand-in compiled once per run. It prints its arguments, whether stdin and stdout are terminals
/// and the descriptors it holds, then does what the `.fake-claude` file in its working folder says:
/// `ready` prints "Ready" and stays up, `untrusted` prints Claude Code's trust error and exits 1, anything else exits 1.
enum FakeClaudeBinary {
    static let source = #"""
    #include <stdio.h>
    #include <stdlib.h>
    #include <string.h>
    #include <unistd.h>
    #include <dirent.h>
    #include <signal.h>
    static volatile sig_atomic_t stop = 0;
    static void on(int s) { stop = s; }
    int main(int argc, char **argv) {
        signal(SIGINT, on); signal(SIGTERM, on); signal(SIGHUP, on);
        printf("argv:"); for (int i = 0; i < argc; i++) printf(" [%s]", argv[i]); printf("\n");
        printf("tty: %d %d\n", isatty(0), isatty(1));
        printf("fds:"); DIR *d = opendir("/dev/fd"); struct dirent *e;
        while (d && (e = readdir(d))) if (e->d_name[0] != '.') printf(" %s", e->d_name);
        if (d) closedir(d); printf("\n");
        char mode[64] = "ready"; FILE *f = fopen(".fake-claude", "r");
        if (f) { if (fscanf(f, "%63s", mode) != 1) strcpy(mode, "ready"); fclose(f); }
        fflush(stdout);
        if (strcmp(mode, "untrusted") == 0) {
            char cwd[1024]; getcwd(cwd, sizeof cwd);
            fprintf(stderr, "Error: Workspace not trusted. Please run `claude` in %s first to review and accept the workspace trust dialog.\n", cwd);
            return 1;
        }
        if (strcmp(mode, "ready") != 0) return 1;
        printf("Ready\n"); fflush(stdout);
        while (!stop) usleep(50000);
        printf("stopped by signal %d\n", (int)stop); fflush(stdout);
        return 0;
    }
    """#

    private static let lock = NSLock()
    nonisolated(unsafe) private static var built: URL?

    /// `<temp>/fake-claude-<n>/claude`.
    static func path() throws -> URL {
        lock.lock(); defer { lock.unlock() }
        if let built { return built }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rota-fake-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let src = dir.appendingPathComponent("claude.c")
        try Data(source.utf8).write(to: src)
        let out = dir.appendingPathComponent("claude")
        let cc = Process()
        cc.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
        cc.arguments = ["-O0", "-o", out.path, src.path]
        try cc.run()
        cc.waitUntilExit()
        guard cc.terminationStatus == 0 else { throw RotaError("cc failed") }
        built = out
        return out
    }
}

/// Waits up to `timeout` for `condition`.
func eventually(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        usleep(20_000)
    }
    return condition()
}

extension KeeperFixture {
    var registry: URL { root.appendingPathComponent("claude-sessions") }

    func carry(table: ProcessTable? = nil, launcher: ProcessLauncher? = nil) -> CarryOver {
        CarryOver(stateFile: app.rcCarried, logDir: app.rcLogs, registry: registry, table: table ?? processes,
                  launcher: launcher ?? processes, holder: { URL(fileURLWithPath: "/Applications/rota.app/Contents/MacOS/RotaApp") },
                  claude: { URL(fileURLWithPath: "/fake/bin/claude") }, environment: { ["PATH": "/usr/bin:/bin"] },
                  cliAccount: { [unowned self] in self.cliAccount })
    }

    func keeper() -> Keeper {
        var timing = Keeper.Timing()
        timing.poll = .milliseconds(5); timing.leftoverGrace = 0.05; timing.leftoverKill = 0.1; timing.giveUp = 1
        return Keeper(supervisor: supervisor(), carry: carry(), store: KeeperStore(file: app.keeper), timing: timing)
    }

    /// Registers a running Claude Code session the way Claude Code does (`~/.claude/sessions/<pid>.json`).
    func register(pid: Int32, sessionId: String, cwd: String, name: String?, entrypoint: String = "sdk-cli", bridge: String? = "cse_1") throws {
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: true)
        var body: [String: Any] = ["pid": pid, "sessionId": sessionId, "cwd": cwd, "entrypoint": entrypoint]
        if let name { body["name"] = name; body["nameSource"] = "user" }
        if let bridge { body["bridgeSessionId"] = bridge }
        try JSONSerialization.data(withJSONObject: body).write(to: registry.appendingPathComponent("\(pid).json"))
    }

    /// A session worktree a server made: `<repo>/.claude/worktrees/bridge-cse_<n>`.
    func worktree(_ repo: URL, _ n: Int) throws -> URL {
        let url = repo.appendingPathComponent(".claude/worktrees/bridge-cse_\(n)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// The real processes without the servers the rota on this Mac runs. A supervisor takes back any server that carries
/// rota's marker and stops one whose folder is not on its list, so a test that sees them stops the person's servers.
struct FixtureProcessTable: ProcessTable {
    let home: String

    private func isVisible(_ entry: ProcessEntry) -> Bool {
        entry.markers[ProcessEntry.serverMarker].map { $0.hasPrefix(home + "/") } ?? true
    }
    func snapshot() -> [ProcessEntry] { LiveProcessTable().snapshot().filter(isVisible) }
    func entry(_ pid: Int32) -> ProcessEntry? { LiveProcessTable().entry(pid).flatMap { isVisible($0) ? $0 : nil } }
}
