import Darwin
import Foundation

/// One process on this Mac, as rota's Remote Control supervision needs it. Only read.
public struct ProcessEntry: Equatable, Sendable {
    public let pid: Int32
    public let ppid: Int32
    /// Seconds since 1970 when the process started; with the pid it names one process for good.
    public let startTime: Double
    public let arguments: [String]
    /// Only rota's own markers (`ROTA_RC_…`): a process rota started carries them, and its children inherit them.
    public let markers: [String: String]
    /// The process's working folder, symlinks resolved; nil when it could not be read.
    public let cwd: String?

    public init(pid: Int32, ppid: Int32, startTime: Double, arguments: [String], markers: [String: String] = [:], cwd: String? = nil) {
        self.pid = pid; self.ppid = ppid; self.startTime = startTime; self.arguments = arguments; self.markers = markers; self.cwd = cwd
    }

    /// Marks a Remote Control server rota started for a folder; its value is the folder's path.
    public static let serverMarker = "ROTA_RC_FOLDER"
    /// Marks a conversation rota reopened after a switch; its value is the conversation's id.
    public static let carryMarker = "ROTA_RC_CARRY"

    /// Whether rota started this process (or its parent did), so rota may stop it.
    public var isRotas: Bool { markers[Self.serverMarker] != nil || markers[Self.carryMarker] != nil }

    /// A `claude remote-control` server, under either spelling (`claude rc`), started directly, through a launcher
    /// (`node …/claude`), or with options before the subcommand. `claude --remote-control` is an interactive session,
    /// not a server, and does not count. A false match only makes rota leave a folder alone.
    public var isRemoteControlServer: Bool {
        guard let first = arguments.first else { return false }
        func isClaude(_ path: String) -> Bool {
            URL(fileURLWithPath: path).lastPathComponent == "claude" || path.contains("/claude/versions/") || path.contains("claude-code")
        }
        var rest = arguments.dropFirst()
        if !isClaude(first) {
            let launcher = URL(fileURLWithPath: first).lastPathComponent
            guard ["node", "bun"].contains(launcher), let script = rest.first, isClaude(script) else { return false }
            rest = rest.dropFirst()
        }
        return rest.contains { $0 == "remote-control" || $0 == "rc" }
    }

    /// A server rota started for the folder it works in. A process that inherited rota's marker from a session
    /// (a server someone started from inside one of rota's sessions) works elsewhere and is not rota's.
    public var isRotasServer: Bool {
        guard isRemoteControlServer, let folder = markers[Self.serverMarker], let cwd else { return false }
        return Paths.canonical(URL(fileURLWithPath: cwd)) == folder
    }

    public func isSame(as other: (pid: Int32, startTime: Double)) -> Bool {
        pid == other.pid && abs(startTime - other.startTime) < 0.01
    }
}

/// Reads the process table. Replaced by a fake in tests.
public protocol ProcessTable: Sendable {
    /// Processes of this user.
    func snapshot() -> [ProcessEntry]
    func entry(_ pid: Int32) -> ProcessEntry?
}

public extension ProcessTable {
    /// Whether `pid` still is the process that started at `startTime`.
    func isAlive(_ pid: Int32, startTime: Double) -> Bool {
        entry(pid)?.isSame(as: (pid, startTime)) ?? false
    }

    /// `pid` and every process below it.
    func descendants(of pids: Set<Int32>, in table: [ProcessEntry]) -> [ProcessEntry] {
        var found: [ProcessEntry] = []
        var parents = pids
        var remaining = table
        while true {
            let next = remaining.filter { parents.contains($0.ppid) }
            guard !next.isEmpty else { return found }
            found += next
            parents = Set(next.map(\.pid))
            remaining.removeAll { parents.contains($0.pid) }
        }
    }
}

/// The real process table through `libproc` and `sysctl`.
public struct LiveProcessTable: ProcessTable {
    public init() {}

    public func snapshot() -> [ProcessEntry] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        let uid = getuid()
        return pids.prefix(Int(filled)).compactMap { pid in
            guard pid > 0, let info = bsdInfo(pid), info.pbi_uid == uid else { return nil }
            return entry(pid, info: info)
        }
    }

    public func entry(_ pid: Int32) -> ProcessEntry? {
        guard pid > 0, let info = bsdInfo(pid) else { return nil }
        return entry(pid, info: info)
    }

    private func entry(_ pid: Int32, info: proc_bsdinfo) -> ProcessEntry {
        let (arguments, environment) = Self.argumentsAndEnvironment(pid)
        let markers = environment.filter { $0.key.hasPrefix("ROTA_RC_") }
        return ProcessEntry(pid: pid, ppid: Int32(info.pbi_ppid),
                            startTime: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000,
                            arguments: arguments, markers: markers, cwd: Self.cwd(pid))
    }

    private func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }

    static func cwd(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// `KERN_PROCARGS2`: argc, the executable path, then argv and the environment, NUL-separated.
    /// Readable only for this user's processes.
    static func argumentsAndEnvironment(_ pid: Int32) -> ([String], [String: String]) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ([], [:]) }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ([], [:]) }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        // Skip the executable path and the padding after it.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var strings: [String] = []
        var start = index
        while index < size {
            if buffer[index] == 0 {
                if index == start { break } // an empty string ends the environment
                strings.append(String(decoding: buffer[start..<index], as: UTF8.self))
                start = index + 1
            }
            index += 1
        }
        let count = max(0, min(Int(argc), strings.count))
        var environment: [String: String] = [:]
        for pair in strings.dropFirst(count) {
            guard let equals = pair.firstIndex(of: "=") else { continue }
            environment[String(pair[..<equals])] = String(pair[pair.index(after: equals)...])
        }
        return (Array(strings.prefix(count)), environment)
    }
}

/// What rota starts: a program in a folder, its output appended to a log, detached from rota so it outlives it.
public struct LaunchSpec: Equatable, Sendable {
    public var executable: URL
    /// The full argument list, the program's own name first.
    public var arguments: [String]
    public var environment: [String: String]
    public var directory: URL
    public var log: URL
    public init(executable: URL, arguments: [String], environment: [String: String], directory: URL, log: URL) {
        self.executable = executable; self.arguments = arguments; self.environment = environment; self.directory = directory; self.log = log
    }
}

/// Starts and stops the processes rota owns. Replaced by a fake in tests.
public protocol ProcessLauncher: Sendable {
    /// Starts the process; returns its pid and start time.
    func launch(_ spec: LaunchSpec) throws -> (pid: Int32, startTime: Double)
    /// Sends `signal` only when `pid` is still the process rota started (same start time, rota's marker).
    @discardableResult
    func signal(_ pid: Int32, startTime: Double, _ signal: Int32) -> Bool
    /// Collects these children if they have ended, so they do not linger as zombies that still look alive. Only
    /// rota's own processes: another child of the app (a `Process` it waits on) is left to its owner.
    func reap(_ pids: Set<Int32>)
}

/// `posix_spawn` in a new session with no inherited descriptors: the process keeps running when rota quits,
/// is updated, or restarts, and never holds rota's control socket open.
public struct LiveProcessLauncher: ProcessLauncher {
    let table: ProcessTable
    public init(table: ProcessTable = LiveProcessTable()) { self.table = table }

    public func launch(_ spec: LaunchSpec) throws -> (pid: Int32, startTime: Double) {
        try FileManager.default.createDirectory(at: spec.log.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, spec.log.path, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_addchdir_np(&actions, spec.directory.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        let flags = Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        posix_spawnattr_setflags(&attributes, flags)

        let argv = spec.arguments.map { strdup($0) } + [nil]
        let envp = spec.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, spec.executable.path, &actions, &attributes, argv, envp)
        guard status == 0 else { throw RotaError("\(spec.executable.lastPathComponent)을(를) 시작하지 못했습니다(\(String(cString: strerror(status)))).") }
        let start = table.entry(pid)?.startTime ?? Date().timeIntervalSince1970
        return (pid, start)
    }

    public func signal(_ pid: Int32, startTime: Double, _ signal: Int32) -> Bool {
        guard let entry = table.entry(pid), entry.isSame(as: (pid, startTime)), entry.isRotas else { return false }
        return kill(pid, signal) == 0
    }

    public func reap(_ pids: Set<Int32>) {
        var status: Int32 = 0
        for pid in pids { _ = waitpid(pid, &status, WNOHANG) }
    }
}

/// The environment for what rota starts: the login shell's PATH (a GUI app's is too short for the tools a session
/// runs), and none of the variables that would make Claude Code think it runs inside another session or use
/// another sign-in or config folder.
public enum LaunchEnvironment {
    static let removed = ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_PROCESS_WRAPPER",
                          "CLAUDE_CONFIG_DIR", "CLAUDE_SECURESTORAGE_CONFIG_DIR", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY",
                          "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "ROTA_HOME", "ROTA_CLAUDE",
                          ProcessEntry.serverMarker, ProcessEntry.carryMarker]

    public static func make(base: [String: String], loginPath: String?, home: URL) -> [String: String] {
        var env = base
        for key in removed { env[key] = nil }
        let extra = [home.appendingPathComponent(".local/bin").path, "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"]
        var parts: [String] = []
        for part in (loginPath.map { $0.split(separator: ":").map(String.init) } ?? []) + extra + (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        where !part.isEmpty && !parts.contains(part) { parts.append(part) }
        env["PATH"] = parts.joined(separator: ":")
        env["HOME"] = home.path
        return env
    }

    /// The PATH the user's login shell sets up; nil when it could not be asked within a few seconds. The output goes
    /// to a file, not a pipe: a background program the shell's rc files start (an agent) would hold a pipe open for
    /// good. PATH is read between markers, so whatever the rc files print is ignored.
    public static func loginShellPath(shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
                                      timeout: TimeInterval = 5) -> String? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rota-path-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let output = try? FileHandle(forWritingTo: file) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-ilc", "printf '\\n<rota-path>%s</rota-path>\\n' \"$PATH\""]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        try? output.close()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { usleep(50_000) }
        if process.isRunning { process.terminate() }
        let text = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
        guard let start = text.range(of: "<rota-path>"), let end = text.range(of: "</rota-path>", range: start.upperBound..<text.endIndex) else { return nil }
        let path = String(text[start.upperBound..<end.lowerBound])
        return path.contains("/") ? path : nil
    }
}
