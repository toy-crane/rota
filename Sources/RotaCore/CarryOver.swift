import Darwin
import Foundation

/// A conversation rota reopened on the new account after a switch (이어 붙이기), kept running by a small rota
/// process that gives it a terminal of its own.
public struct CarriedSession: Codable, Equatable, Sendable, Identifiable {
    public let sessionId: String
    /// Where it works: the session's own worktree, as before the switch.
    public let folder: String
    /// Its Remote Control title, kept as it was.
    public let title: String?
    public var pid: Int32?
    public var startTime: Double?
    public var launchedAt: Date
    public var account: String?

    public init(sessionId: String, folder: String, title: String?, pid: Int32? = nil, startTime: Double? = nil,
                launchedAt: Date, account: String? = nil) {
        self.sessionId = sessionId; self.folder = folder; self.title = title; self.pid = pid; self.startTime = startTime
        self.launchedAt = launchedAt; self.account = account
    }

    public var id: String { sessionId }
    /// "nexus · Plan the memory layout"
    public var displayTitle: String { RemoteSession(sessionId: sessionId, folder: folder, name: title).title }
}

/// A conversation that one of rota's servers (or an earlier carry) was running when a switch began.
public struct CarryCandidate: Equatable, Sendable {
    public let sessionId: String
    public let folder: String
    public let title: String?
    /// The process running it at that moment; it must be gone before the conversation is reopened.
    public let pid: Int32
    public let startTime: Double
    public init(sessionId: String, folder: String, title: String?, pid: Int32, startTime: Double) {
        self.sessionId = sessionId; self.folder = folder; self.title = title; self.pid = pid; self.startTime = startTime
    }
}

/// How a carried conversation is reopened: `claude --resume <id> --remote-control <title>` in its own folder, with
/// the server's permission mode. Claude Code 2.1.335 handles a conversation started on another account here
/// ("Reattach stash owner differs … minting fresh (history not uploaded)"); read from its binary, not observed.
public enum CarryOptions {
    public static func arguments(claude: URL, sessionId: String, title: String?) -> [String] {
        [claude.path, "--resume", sessionId, "--permission-mode", "auto", "--remote-control"] + (title.map { [$0] } ?? [])
    }

    /// The argument that makes rota's own executable hold a carried conversation's terminal.
    public static let holderFlag = "--rc-carry"
}

/// Finds the conversations to carry, stops them, and reopens them on the new account.
public final class CarryOver: @unchecked Sendable {
    let stateFile: URL
    let logDir: URL
    let registry: URL
    let table: ProcessTable
    let launcher: ProcessLauncher
    /// rota's own executable, which holds each reopened conversation's terminal.
    let holder: @Sendable () -> URL?
    let claude: @Sendable () -> URL?
    let environment: @Sendable () -> [String: String]
    let cliAccount: @Sendable () -> String?

    private let lock = NSLock()
    private var carried: [CarriedSession]

    public init(stateFile: URL, logDir: URL, registry: URL, table: ProcessTable, launcher: ProcessLauncher,
                holder: @escaping @Sendable () -> URL?, claude: @escaping @Sendable () -> URL?,
                environment: @escaping @Sendable () -> [String: String], cliAccount: @escaping @Sendable () -> String?) {
        self.stateFile = stateFile; self.logDir = logDir; self.registry = registry; self.table = table; self.launcher = launcher
        self.holder = holder; self.claude = claude; self.environment = environment; self.cliAccount = cliAccount
        carried = Self.load(stateFile)
    }

    public func sessions() -> [CarriedSession] {
        lock.lock(); defer { lock.unlock() }
        return carried
    }

    /// Drops conversations whose process ended on its own: they are not reopened, and the conversation stays on
    /// this Mac.
    @discardableResult
    public func tick() -> [CarriedSession] {
        launcher.reap(Set(sessions().compactMap(\.pid)))
        lock.lock()
        let before = carried
        carried.removeAll { session in
            guard let pid = session.pid, let start = session.startTime else { return true }
            return !table.isAlive(pid, startTime: start)
        }
        for session in carried { trimLog(session.sessionId) }
        let changed = carried != before
        let result = carried
        lock.unlock()
        if changed { save() }
        return result
    }

    /// The conversations alive right now that rota's servers run (their process carries the server's marker or
    /// descends from a server), and the ones rota carried before: each is reopened after a switch.
    public func candidates(serverPids: Set<Int32>) -> [CarryCandidate] {
        let snapshot = table.snapshot()
        let underServers = Set(table.descendants(of: serverPids, in: snapshot).map(\.pid))
        let byPid = Dictionary(snapshot.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [CarryCandidate] = []
        for entry in Self.registryEntries(registry) {
            guard let process = byPid[entry.pid] else { continue }
            let rotas = process.markers[ProcessEntry.serverMarker] != nil || process.markers[ProcessEntry.carryMarker] != nil
                || underServers.contains(entry.pid)
            guard rotas, entry.isRemoteControl, !found.contains(where: { $0.sessionId == entry.sessionId }) else { continue }
            let title = sessions().first { $0.sessionId == entry.sessionId }?.title ?? entry.name
            found.append(CarryCandidate(sessionId: entry.sessionId, folder: entry.cwd, title: title, pid: process.pid,
                                        startTime: process.startTime))
        }
        // A carried conversation whose registry entry is not written yet still counts, through its holder.
        for session in sessions() where !found.contains(where: { $0.sessionId == session.sessionId }) {
            guard let pid = session.pid, let start = session.startTime, table.isAlive(pid, startTime: start) else { continue }
            found.append(CarryCandidate(sessionId: session.sessionId, folder: session.folder, title: session.title, pid: pid, startTime: start))
        }
        return found.sorted { $0.sessionId < $1.sessionId }
    }

    /// Asks every carried conversation's holder to end it (the holder hangs up its terminal).
    public func stopAll() {
        for session in sessions() {
            guard let pid = session.pid, let start = session.startTime else { continue }
            launcher.signal(pid, startTime: start, SIGTERM)
        }
    }

    /// Reopens each conversation in its folder on the CLI's account now. Returns how many were reopened.
    @discardableResult
    public func reopen(_ candidates: [CarryCandidate], now: Date = Date()) -> Int {
        guard let holder = holder(), let claude = claude() else { return 0 }
        var opened: [CarriedSession] = []
        for candidate in candidates {
            var isDir: ObjCBool = false
            guard RemoteSessions.isSafe(candidate.sessionId),
                  FileManager.default.fileExists(atPath: candidate.folder, isDirectory: &isDir), isDir.boolValue else { continue }
            var env = environment()
            env[ProcessEntry.carryMarker] = candidate.sessionId
            let spec = LaunchSpec(executable: holder,
                                  arguments: ["rota", CarryOptions.holderFlag] + CarryOptions.arguments(claude: claude, sessionId: candidate.sessionId, title: candidate.title),
                                  environment: env, directory: URL(fileURLWithPath: candidate.folder), log: logFile(candidate.sessionId))
            guard let started = try? launcher.launch(spec) else { continue }
            opened.append(CarriedSession(sessionId: candidate.sessionId, folder: candidate.folder, title: candidate.title,
                                         pid: started.pid, startTime: started.startTime, launchedAt: now, account: cliAccount()))
        }
        lock.lock()
        carried.removeAll { old in opened.contains { $0.sessionId == old.sessionId } }
        carried += opened
        lock.unlock()
        save()
        return opened.count
    }

    /// Sends SIGTERM to a conversation's process that is still running after its server stopped. Only one rota
    /// started (it carries rota's marker) is ever signalled.
    public func endLeftover(_ candidate: CarryCandidate, signal: Int32 = SIGTERM) {
        launcher.signal(candidate.pid, startTime: candidate.startTime, signal)
    }

    public func isAlive(_ candidate: CarryCandidate) -> Bool { table.isAlive(candidate.pid, startTime: candidate.startTime) }

    // MARK: files

    func logFile(_ sessionId: String) -> URL { logDir.appendingPathComponent("carry-\(sessionId).log") }

    private func trimLog(_ sessionId: String) {
        let file = logFile(sessionId)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber,
              size.intValue > 4 * 1024 * 1024 else { return }
        truncate(file.path, 0)
    }

    private func save() {
        lock.lock()
        let data = try? JSONEncoder().encode(carried)
        lock.unlock()
        if let data { try? writePrivate(data, to: stateFile) }
    }

    static func load(_ file: URL) -> [CarriedSession] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([CarriedSession].self, from: data)) ?? []
    }

    /// For the command line: the carried conversations still running.
    public static func readSessions(stateFile: URL, table: ProcessTable) -> [CarriedSession] {
        load(stateFile).filter { session in
            guard let pid = session.pid, let start = session.startTime else { return false }
            return table.isAlive(pid, startTime: start)
        }
    }

    struct RegistryEntry {
        let pid: Int32, sessionId: String, cwd: String, name: String?, entrypoint: String?, bridge: String?
        /// A server's session or an interactive one rota reopened with Remote Control: either has a bridge id. A
        /// `claude -p` a session runs is `sdk-cli` too but has none, and is not a conversation to carry.
        var isRemoteControl: Bool { !(bridge ?? "").isEmpty }
    }

    /// Claude Code's registry of running sessions (`~/.claude/sessions/<pid>.json`), as RemoteSessions reads it.
    static func registryEntries(_ registry: URL) -> [RegistryEntry] {
        var entries: [RegistryEntry] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: registry.path)) ?? [] where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: registry.appendingPathComponent(name)),
                  let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = (body["pid"] as? NSNumber)?.int32Value, pid > 0,
                  let sessionId = body["sessionId"] as? String, RemoteSessions.isSafe(sessionId),
                  let cwd = body["cwd"] as? String, !cwd.isEmpty else { continue }
            let title = (body["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            entries.append(RegistryEntry(pid: pid, sessionId: sessionId, cwd: cwd, name: title,
                                         entrypoint: body["entrypoint"] as? String, bridge: body["bridgeSessionId"] as? String))
        }
        return entries
    }
}
