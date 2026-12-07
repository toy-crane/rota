import Foundation

/// What `rota rc on <folder> --trust` did with the folder's trust in Claude Code's config.
public enum FolderTrust: String, Codable, Equatable, Sendable {
    /// rota wrote it.
    case written
    /// The folder, or one above it, was trusted already; nothing was written.
    case already
}

public enum FolderTrustError: Error, Equatable, Sendable {
    /// Claude Code held its config lock longer than rota waits.
    case locked
    /// `~/.claude.json` could not be read as Claude Code's config.
    case unreadable
    case unwritable

    public var message: String {
        switch self {
        case .locked: return "Claude Code가 설정 파일(~/.claude.json)을 잠가 두고 있어 폴더 신뢰를 적지 못했습니다. 잠시 뒤 다시 해 주세요."
        case .unreadable: return "Claude Code의 설정 파일(~/.claude.json)을 읽지 못해 폴더 신뢰를 적지 않았습니다."
        case .unwritable: return "Claude Code의 설정 파일(~/.claude.json)을 쓰지 못해 폴더 신뢰를 적지 않았습니다."
        }
    }
}

/// Writes a folder's trust into Claude Code's config when a person named the folder and asked for it
/// (`rota rc on <folder> --trust`, docs/decisions/remote-control-servers.md). Never answers a question on screen.
public struct ClaudeCodeTrust: Sendable {
    public let globalConfig: URL
    public let home: URL
    public let lockTimeout: TimeInterval

    public init(globalConfig: URL, home: URL = Home.url, lockTimeout: TimeInterval = 10) {
        self.globalConfig = globalConfig; self.home = home; self.lockTimeout = lockTimeout
    }

    /// Claude Code's lock for its config (npm proper-lockfile, stale after 10 s).
    var configLock: URL { globalConfig.deletingLastPathComponent().appendingPathComponent(globalConfig.lastPathComponent + ".lock") }

    /// Reads and writes under Claude Code's lock, so a running `claude` saving its config at the same moment loses
    /// nothing: Claude Code also takes the lock and reads the file again before each save.
    public func trust(_ path: String) throws(FolderTrustError) -> FolderTrust {
        let answers = ClaudeCodeAnswers(globalConfig: globalConfig, home: home)
        if answers.isTrusted(path) { return .already }
        guard let lock = DirectoryLock.acquire(configLock, stale: 10, timeout: lockTimeout) else { throw .locked }
        defer { lock.release() }
        guard let data = try? Data(contentsOf: globalConfig),
              var config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .unreadable }
        if answers.isTrusted(path) { return .already }
        guard var projects = (config["projects"] ?? [String: Any]()) as? [String: Any],
              var entry = (projects[path] ?? [String: Any]()) as? [String: Any] else { throw .unreadable }
        entry["hasTrustDialogAccepted"] = true
        projects[path] = entry
        config["projects"] = projects
        do { try ClaudeConfigFile.write(config, to: globalConfig) } catch { throw .unwritable }
        return .written
    }
}
