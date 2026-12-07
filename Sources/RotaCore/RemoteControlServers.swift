import Darwin
import Foundation

/// What one folder's Remote Control server is doing, as the panel, the settings window and `rota rc list` show it.
public enum RCServerState: Equatable, Sendable, Codable {
    case starting
    case running
    /// It stopped; rota starts it again at `at`.
    case restarting(at: Date)
    /// Turned off, or being restarted after a switch; rota is waiting for it to end.
    case stopping
    /// Claude Code asks `Trust <folder>?`; a person answers it in a terminal.
    case needsTrust
    /// Claude Code asks `Enable Remote Control? (y/n)`; a person answers it in a terminal.
    case needsRemoteControl
    /// The CLI is not signed in.
    case needsLogin
    /// Another `claude remote-control` that rota did not start serves this folder; rota leaves it alone.
    case servedElsewhere
    case notRepository
    /// Switched off: on the list with no server.
    case off

    /// The few words the panel shows under the folder's name.
    public func text(timeZone: TimeZone = .current) -> String {
        switch self {
        case .starting: return "시작 중"
        case .running: return "실행 중"
        case .restarting(let at): return "다시 띄우는 중 · \(UsageText.format(at, "HH:mm:ss", timeZone: timeZone))"
        case .stopping: return "멈추는 중"
        case .needsTrust: return "확인 필요"
        case .needsRemoteControl: return "Remote Control 허용 필요"
        case .needsLogin: return "로그인 필요"
        case .servedElsewhere: return "다른 곳에서 실행 중"
        case .notRepository: return "git 저장소 아님"
        case .off: return "꺼짐"
        }
    }

    /// A person has to answer Claude Code in a terminal: drawn in yellow, with the menu bar dot.
    public var needsPerson: Bool {
        switch self {
        case .needsTrust, .needsRemoteControl, .needsLogin: return true
        default: return false
        }
    }

    /// The line under a state a person has to clear.
    public var hint: String? {
        switch self {
        case .needsTrust, .needsRemoteControl: return "터미널에서 한 번 승인하면 시작됩니다"
        case .needsLogin: return "터미널에서 CLI에 로그인하면 시작됩니다"
        default: return nil
        }
    }

    /// A short stable name for `--json`.
    public var code: String {
        switch self {
        case .starting: return "starting"
        case .running: return "running"
        case .restarting: return "restarting"
        case .stopping: return "stopping"
        case .needsTrust: return "needsTrust"
        case .needsRemoteControl: return "needsRemoteControl"
        case .needsLogin: return "needsLogin"
        case .servedElsewhere: return "servedElsewhere"
        case .notRepository: return "notRepository"
        case .off: return "off"
        }
    }
}

/// How rota starts a folder's server: the options of the owner's `claude-rc` skill on 2026-12-05 (a worktree per
/// session, `auto` permission mode, the folder's name in front of each session's name), kept in this one place
/// because they rest on Claude Code 2.1.335 behavior read from its binary, not observed running.
public enum RCServerOptions {
    /// `--no-create-session-in-dir` keeps any session from working in the folder's own checkout. In Claude Code
    /// 2.1.335 the same flag also skips reading the folder's bridge pointer on start, so a restarted server does not
    /// get back the sessions it was serving (see the rota-keeper pull request; the owner decides).
    public static let createSessionInDirKey = "rcCreateSessionInDir"

    public static func arguments(name: String, createSessionInDir: Bool = false) -> [String] {
        ["claude", "remote-control", "--spawn", "worktree",
         createSessionInDir ? "--create-session-in-dir" : "--no-create-session-in-dir",
         "--permission-mode", "auto", "--remote-control-session-name-prefix", name]
    }
}

/// What Claude Code printed before a server ended, read from its log (Claude Code 2.1.335, no terminal attached:
/// a question it cannot ask ends the server with its own message).
public enum RCServerExit {
    public static func classify(_ output: String) -> RCServerState? {
        let text = CLILoginOutput.plain(output)
        if ["already served by another", "already being served by another", "is already running in this directory"]
            .contains(where: text.contains) { return .servedElsewhere }
        if text.contains("Workspace not trusted") { return .needsTrust }
        if text.contains("Enable Remote Control?") { return .needsRemoteControl }
        if ["You must be logged in", "only available with claude.ai subscriptions", "Not logged in"]
            .contains(where: text.contains) { return .needsLogin }
        return nil
    }

    /// Lines a server prints once it is registered and waiting for sessions.
    static let readyMarkers = ["/code?environment=", "Ready", "registered environmentId"]

    public static func looksReady(_ output: String) -> Bool { readyMarkers.contains(where: output.contains) }
}

/// What Claude Code has recorded in `~/.claude.json` for the questions a server asks. Only read: rota never answers.
public struct ClaudeCodeAnswers: Sendable {
    public let globalConfig: URL
    public let home: URL
    public init(globalConfig: URL, home: URL = Home.url) { self.globalConfig = globalConfig; self.home = home }

    private func config() -> [String: Any]? {
        guard let data = try? Data(contentsOf: globalConfig) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The folder, or a folder above it (never the home folder itself), has its trust dialog accepted.
    public func isTrusted(_ path: String) -> Bool {
        guard let projects = config()?["projects"] as? [String: Any] else { return false }
        let homePath = Paths.canonical(home)
        var current = URL(fileURLWithPath: path)
        while current.path != "/" && current.path != homePath {
            if (projects[current.path] as? [String: Any])?["hasTrustDialogAccepted"] as? Bool == true { return true }
            current = current.deletingLastPathComponent()
        }
        return false
    }

    /// "Enable Remote Control?" was answered yes once.
    public func remoteControlEnabled() -> Bool { config()?["remoteDialogSeen"] as? Bool == true }

    public func isSignedIn() -> Bool {
        (config()?[CLIAccounts.accountKey] as? [String: Any]).flatMap(CLIAccounts.identity) != nil
    }
}

/// rota's record of one folder's server, kept so a restarted rota takes its servers back.
public struct RCServerRecord: Codable, Equatable, Sendable {
    public var path: String
    public var pid: Int32?
    public var startTime: Double?
    public var launchedAt: Date?
    /// The CLI account the server was started on.
    public var account: String?
    public var state: RCServerState
    /// When rota may start it again; nil while a person has to answer, or once it runs.
    public var nextAttempt: Date?
    /// The last wait before a restart, doubled while it keeps failing fast.
    public var delay: Double?
    /// Set when rota asked it to stop; it is started again only if it is on the list and `restart` is set.
    public var stopRequestedAt: Date?
    public var restart = false
    /// Why the last start failed, when it did not reach Claude Code.
    public var note: String?
    /// The question this start followed an answer to; ending on the same question again means rota misread the answer.
    public var launchedAfter: RCServerState?

    public init(path: String, state: RCServerState) { self.path = path; self.state = state }
}

/// A folder with its server, for display.
public struct RCServerView: Equatable, Sendable, Identifiable {
    public let folder: RCFolder
    public let state: RCServerState
    public let account: String?
    public let pid: Int32?
    public let note: String?
    public var id: String { folder.path }
    public init(folder: RCFolder, state: RCServerState, account: String? = nil, pid: Int32? = nil, note: String? = nil) {
        self.folder = folder; self.state = state; self.account = account; self.pid = pid; self.note = note
    }
}

public struct RCServerTiming: Sendable {
    public var initialDelay: TimeInterval = 10
    public var maxDelay: TimeInterval = 300
    /// A server that ran this long resets the wait to `initialDelay`.
    public var healthyAfter: TimeInterval = 120
    /// A live server counts as running after this long even if no ready line was seen.
    public var readyAfter: TimeInterval = 20
    /// After asking a server to stop: SIGTERM after this long, SIGKILL after `killAfter`.
    public var stopGrace: TimeInterval = 10
    public var killAfter: TimeInterval = 30
    public init() {}
}

/// Starts each listed folder's server, watches it, and starts it again with backoff. Never answers Claude Code's
/// questions, and never touches a server it did not start (docs/decisions/remote-control-servers.md).
public final class RCSupervisor: @unchecked Sendable {
    public let folders: RCFolderStore
    let stateFile: URL
    let logDir: URL
    let table: ProcessTable
    let launcher: ProcessLauncher
    let answers: ClaudeCodeAnswers
    let timing: RCServerTiming
    /// The `claude` command; nil when it is not installed.
    let claude: @Sendable () -> URL?
    let environment: @Sendable () -> [String: String]
    let createSessionInDir: @Sendable () -> Bool
    /// The CLI's account id now, recorded with each start.
    let cliAccount: @Sendable () -> String?

    private let lock = NSLock()
    private var records: [String: RCServerRecord]

    public init(folders: RCFolderStore, stateFile: URL, logDir: URL, table: ProcessTable, launcher: ProcessLauncher,
                answers: ClaudeCodeAnswers, timing: RCServerTiming = RCServerTiming(),
                claude: @escaping @Sendable () -> URL?, environment: @escaping @Sendable () -> [String: String],
                createSessionInDir: @escaping @Sendable () -> Bool = { false },
                cliAccount: @escaping @Sendable () -> String?) {
        self.folders = folders; self.stateFile = stateFile; self.logDir = logDir; self.table = table; self.launcher = launcher
        self.answers = answers; self.timing = timing; self.claude = claude; self.environment = environment
        self.createSessionInDir = createSessionInDir; self.cliAccount = cliAccount
        records = Self.load(stateFile)
    }

    // MARK: requests

    /// Puts a folder on the list, or turns a listed one on, and starts its server at once.
    @discardableResult
    public func turnOn(_ folder: URL, now: Date = Date()) throws(RCFolderError) -> RCFolder {
        let added = try folders.add(folder, now: now, home: answers.home)
        lock.lock()
        // Turning a folder on again is how a person asks rota to try once more after answering Claude Code.
        if var record = records[added.path], record.pid == nil {
            record.state = .starting; record.nextAttempt = nil; record.delay = nil
            records[added.path] = record
        }
        lock.unlock()
        tick(now: now)
        return added
    }

    /// `rota rc on <folder> --trust`: writes the folder's trust in Claude Code's config, then turns it on. A folder that
    /// is not a repository gets no trust; when the trust cannot be written the folder is not turned on.
    public func turnOn(_ folder: URL, trusting lockTimeout: TimeInterval, now: Date = Date()) throws(RCFolderError) -> (RCFolder, FolderTrust) {
        let trust = try trust(folder, lockTimeout: lockTimeout)
        return (try turnOn(folder, now: now), trust)
    }

    /// The trust half of `turnOn(_:trusting:)`, without touching the list. It may wait up to `lockTimeout` for Claude
    /// Code's config lock, so the app calls it off the main thread and turns the folder on afterwards.
    public func trust(_ folder: URL, lockTimeout: TimeInterval) throws(RCFolderError) -> FolderTrust {
        let path = Paths.canonical(folder)
        guard GitRepository.isRepository(URL(fileURLWithPath: path), home: answers.home) else {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { throw .notFound(path) }
            throw .notRepository(path)
        }
        do {
            return try ClaudeCodeTrust(globalConfig: answers.globalConfig, home: answers.home, lockTimeout: lockTimeout).trust(path)
        } catch {
            throw .trust(error)
        }
    }

    /// Turns a folder off, keeping it on the list, and stops rota's server for it.
    public func turnOff(_ path: String, now: Date = Date()) {
        folders.turnOff(path)
        stop(path, now: now)
    }

    /// Takes a folder off the list and stops rota's server for it.
    public func remove(_ path: String, now: Date = Date()) {
        folders.remove(path)
        stop(path, now: now)
    }

    private func stop(_ path: String, now: Date) {
        lock.lock()
        if var record = records[path] {
            record.restart = false
            if record.pid != nil { requestStop(&record, now: now); records[path] = record } else { records[path] = nil }
        }
        lock.unlock()
        tick(now: now)
    }

    /// After a switch moved the CLI: every server rota runs is stopped and started again on the new account.
    public func restartAll(now: Date = Date()) {
        lock.lock()
        for path in records.keys {
            guard var record = records[path], record.pid != nil else { continue }
            record.restart = true
            requestStop(&record, now: now)
            records[path] = record
        }
        lock.unlock()
    }

    /// Whether a restart asked for by `restartAll` is still waiting for an old server to end.
    public var isRestarting: Bool {
        lock.lock(); defer { lock.unlock() }
        return records.values.contains { $0.restart }
    }

    /// The network came back or the Mac woke: servers waiting to restart try now, with the wait reset.
    public func retryNow(now: Date = Date()) {
        lock.lock()
        for path in records.keys {
            guard var record = records[path], record.pid == nil, case .restarting = record.state else { continue }
            record.nextAttempt = now; record.delay = nil; record.state = .restarting(at: now)
            records[path] = record
        }
        lock.unlock()
        tick(now: now)
    }

    /// The pids of rota's live servers.
    public func serverPids() -> Set<Int32> {
        lock.lock(); defer { lock.unlock() }
        return Set(records.values.compactMap(\.pid))
    }

    public func views() -> [RCServerView] {
        lock.lock(); defer { lock.unlock() }
        return Self.views(folders.all(), records)
    }

    // MARK: the loop

    /// Checks every server and starts what is due. Called at least once a minute.
    @discardableResult
    public func tick(now: Date = Date()) -> [RCServerView] {
        launcher.reap(serverPids())
        let snapshot = table.snapshot()
        let all = folders.all()
        let listed = all.filter(\.isOn)
        lock.lock()
        let before = records
        adoptOrphans(snapshot, listed: listed, now: now)
        let foreign = Set(snapshot.filter { $0.isRemoteControlServer && !$0.isRotasServer }.compactMap { $0.cwd.map { Paths.canonical(URL(fileURLWithPath: $0)) } })

        // Servers rota is stopping, whether or not their folder is still listed.
        for path in records.keys {
            guard var record = records[path], record.stopRequestedAt != nil else { continue }
            if let pid = record.pid, let start = record.startTime, isAlive(pid, start, snapshot), !escalateStop(&record, now: now) {
                records[path] = record
                continue
            }
            if record.restart && listed.contains(where: { $0.path == path }) {
                record = RCServerRecord(path: path, state: .starting)
                records[path] = record
            } else {
                records[path] = nil
            }
        }

        for folder in listed {
            var record = records[folder.path] ?? RCServerRecord(path: folder.path, state: .starting)
            defer { records[folder.path] = record }
            if record.stopRequestedAt != nil { continue }

            if let pid = record.pid, let start = record.startTime {
                if isAlive(pid, start, snapshot) {
                    let age = now.timeIntervalSince(record.launchedAt ?? now)
                    record.state = age >= timing.readyAfter || RCServerExit.looksReady(logTail(folder.path)) ? .running : .starting
                    trimLog(folder.path)
                    continue
                }
                ended(&record, now: now)
            }

            guard GitRepository.isRepository(URL(fileURLWithPath: folder.path), home: answers.home) else {
                record.state = .notRepository; record.nextAttempt = nil
                continue
            }
            if foreign.contains(folder.path) {
                record.state = .servedElsewhere; record.nextAttempt = nil
                continue
            }
            if let at = record.nextAttempt, now < at { continue }
            switch record.state {
            case .needsTrust: guard answers.isTrusted(folder.path) else { continue }
            case .needsRemoteControl: guard answers.remoteControlEnabled() else { continue }
            case .needsLogin: guard answers.isSignedIn() else { continue }
            default: break
            }
            launch(folder, &record, now: now)
        }

        // Records of folders no longer listed and not being stopped are dropped.
        for path in records.keys where records[path]?.stopRequestedAt == nil && !listed.contains(where: { $0.path == path }) {
            records[path] = nil
        }
        let changed = records != before
        let result = Self.views(all, records)
        lock.unlock()
        if changed { save() }
        return result
    }

    // MARK: steps (called with the lock held)

    private func isAlive(_ pid: Int32, _ start: Double, _ snapshot: [ProcessEntry]) -> Bool {
        snapshot.contains { $0.isSame(as: (pid, start)) } || table.isAlive(pid, startTime: start)
    }

    private func ended(_ record: inout RCServerRecord, now: Date) {
        let output = logTail(record.path)
        record.pid = nil; record.startTime = nil
        let after = record.launchedAfter
        record.launchedAfter = nil
        if let state = RCServerExit.classify(output) {
            record.state = state
            if state == after {
                // Claude Code asked the same question again although its config looked answered: wait the longest
                // before trying again instead of starting it over and over.
                record.nextAttempt = now.addingTimeInterval(timing.maxDelay)
            } else if state == .servedElsewhere {
                // Claude Code itself found another server here that the process table did not show: try again
                // only after the longest wait, so rota does not start it over and over.
                record.delay = timing.maxDelay
                record.nextAttempt = now.addingTimeInterval(timing.maxDelay)
            } else {
                record.nextAttempt = nil; record.delay = nil
            }
            return
        }
        let ran = now.timeIntervalSince(record.launchedAt ?? now)
        let delay = ran >= timing.healthyAfter ? timing.initialDelay : record.delay.map { min($0 * 2, timing.maxDelay) } ?? timing.initialDelay
        record.delay = delay
        record.nextAttempt = now.addingTimeInterval(delay)
        record.state = .restarting(at: now.addingTimeInterval(delay))
    }

    private func launch(_ folder: RCFolder, _ record: inout RCServerRecord, now: Date) {
        guard let executable = claude() else {
            record.note = "claude 명령을 찾지 못했습니다."
            record.delay = timing.maxDelay
            record.nextAttempt = now.addingTimeInterval(timing.maxDelay)
            record.state = .restarting(at: now.addingTimeInterval(timing.maxDelay))
            return
        }
        var env = environment()
        env[ProcessEntry.serverMarker] = folder.path
        record.launchedAfter = record.state.needsPerson ? record.state : nil
        let spec = LaunchSpec(executable: executable,
                              arguments: RCServerOptions.arguments(name: folder.name, createSessionInDir: createSessionInDir()),
                              environment: env, directory: URL(fileURLWithPath: folder.path), log: logFile(folder.path))
        do {
            let started = try launcher.launch(spec)
            record.pid = started.pid; record.startTime = started.startTime; record.launchedAt = now
            record.account = cliAccount(); record.state = .starting; record.nextAttempt = nil; record.note = nil
        } catch {
            record.note = (error as? RotaError)?.message ?? error.localizedDescription
            let delay = record.delay.map { min($0 * 2, timing.maxDelay) } ?? timing.initialDelay
            record.delay = delay
            record.nextAttempt = now.addingTimeInterval(delay)
            record.state = .restarting(at: now.addingTimeInterval(delay))
        }
    }

    private func requestStop(_ record: inout RCServerRecord, now: Date) {
        guard let pid = record.pid, let start = record.startTime else { return }
        launcher.signal(pid, startTime: start, SIGINT)
        record.stopRequestedAt = now
        record.state = .stopping
    }

    /// Returns true once rota gives up on a server that would not end (a signal it could not send): the record is
    /// let go, so a restart is not held up for good.
    private func escalateStop(_ record: inout RCServerRecord, now: Date) -> Bool {
        guard let pid = record.pid, let start = record.startTime, let asked = record.stopRequestedAt else { return true }
        let waited = now.timeIntervalSince(asked)
        if waited >= timing.killAfter * 2 {
            record.pid = nil; record.startTime = nil
            return true
        }
        if waited >= timing.killAfter { launcher.signal(pid, startTime: start, SIGKILL) }
        else if waited >= timing.stopGrace { launcher.signal(pid, startTime: start, SIGTERM) }
        return false
    }

    /// Servers rota started that its records lost (a crash before saving): taken back, and a second one for the
    /// same folder is stopped so each folder has exactly one.
    private func adoptOrphans(_ snapshot: [ProcessEntry], listed: [RCFolder], now: Date) {
        let ours = snapshot.filter(\.isRotasServer).sorted { $0.startTime < $1.startTime }
        for process in ours {
            guard let path = process.markers[ProcessEntry.serverMarker] else { continue }
            if var record = records[path], let pid = record.pid, let start = record.startTime {
                if process.isSame(as: (pid, start)) { continue }
                if isAlive(pid, start, snapshot) {
                    launcher.signal(process.pid, startTime: process.startTime, SIGINT)
                    continue
                }
                record.pid = process.pid; record.startTime = process.startTime
                records[path] = record
                continue
            }
            var record = records[path] ?? RCServerRecord(path: path, state: .running)
            record.pid = process.pid; record.startTime = process.startTime
            record.launchedAt = record.launchedAt ?? Date(timeIntervalSince1970: process.startTime)
            record.state = .running
            if !listed.contains(where: { $0.path == path }) && record.stopRequestedAt == nil { requestStop(&record, now: now) }
            records[path] = record
        }
    }

    // MARK: files

    func logFile(_ path: String) -> URL {
        let digest = CookieCrypto.sha256(Data(path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return logDir.appendingPathComponent("\(URL(fileURLWithPath: path).lastPathComponent)-\(digest).log")
    }

    func logTail(_ path: String, bytes: UInt64 = 16 * 1024) -> String {
        guard let handle = try? FileHandle(forReadingFrom: logFile(path)) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    /// A server appends to its log for days; it is cut back to nothing past a few megabytes (only its end is read).
    private func trimLog(_ path: String) {
        let file = logFile(path)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber,
              size.intValue > 4 * 1024 * 1024 else { return }
        truncate(file.path, 0)
    }

    private func save() {
        lock.lock()
        let data = try? JSONEncoder().encode(Array(records.values).sorted { $0.path < $1.path })
        lock.unlock()
        if let data { try? writePrivate(data, to: stateFile) }
    }

    static func load(_ file: URL) -> [String: RCServerRecord] {
        guard let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([RCServerRecord].self, from: data) else { return [:] }
        return Dictionary(list.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func views(_ listed: [RCFolder], _ records: [String: RCServerRecord]) -> [RCServerView] {
        listed.map { folder in
            guard folder.isOn else { return RCServerView(folder: folder, state: .off) }
            let record = records[folder.path]
            return RCServerView(folder: folder, state: record?.state ?? .starting, account: record?.account, pid: record?.pid, note: record?.note)
        }
    }

    /// For the command line, which runs in its own process: the list with the menu bar app's last record of each
    /// server, a server whose process is gone shown as restarting (the app starts it again when it runs).
    public static func readViews(folders: RCFolderStore, stateFile: URL, table: ProcessTable, now: Date = Date()) -> [RCServerView] {
        let records = load(stateFile)
        return folders.all().map { folder in
            guard folder.isOn else { return RCServerView(folder: folder, state: .off) }
            guard var record = records[folder.path] else { return RCServerView(folder: folder, state: .starting) }
            if let pid = record.pid, let start = record.startTime, !table.isAlive(pid, startTime: start) {
                record.pid = nil
                record.state = .restarting(at: now)
            }
            return RCServerView(folder: folder, state: record.state, account: record.account, pid: record.pid, note: record.note)
        }
    }
}
