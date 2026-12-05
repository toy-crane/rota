import Foundation

/// A folder on the RC folder list: rota keeps a Remote Control server running for it.
public struct RCFolder: Codable, Equatable, Sendable, Identifiable {
    /// Absolute, symlinks resolved, as a process's working folder reads.
    public let path: String
    public var addedAt: Double

    public init(path: String, addedAt: Double) { self.path = path; self.addedAt = addedAt }

    public var id: String { path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

public enum RCFolderError: Error, Equatable, Sendable {
    case notFound(String)
    case notRepository(String)

    public var message: String {
        switch self {
        case .notFound(let path): return "\(Paths.tilde(path)) 폴더를 찾지 못했습니다."
        case .notRepository(let path):
            return "\(Paths.tilde(path))은(는) git 저장소가 아니어서 넣지 않았습니다. Remote Control 세션마다 worktree를 따로 만들기 때문에 git 저장소만 넣을 수 있습니다."
        }
    }
}

public enum Paths {
    /// A path as the folder list keeps it: absolute, standardized, symlinks resolved.
    /// `realpath(3)`, as the kernel reports a process's working folder (`resolvingSymlinksInPath` drops `/private`).
    public static func canonical(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// `~/code/dearly` for display.
    public static func tilde(_ path: String, home: URL = Home.url) -> String {
        for home in Set([home.standardizedFileURL.path, canonical(home)]) {
            if path == home { return "~" }
            if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        }
        return path
    }
}

/// Git repositories as Remote Control's worktree mode needs them: the folder or a folder above it (below the home
/// folder) holds `.git`.
public enum GitRepository {
    public static func isRepository(_ folder: URL, home: URL = Home.url) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { return false }
        let stop = Paths.canonical(home)
        var current = URL(fileURLWithPath: Paths.canonical(folder))
        while current.path != "/" && current.path != stop {
            if fm.fileExists(atPath: current.appendingPathComponent(".git").path) { return true }
            current = current.deletingLastPathComponent()
        }
        return false
    }

    /// The git repositories directly under `root` (`~/code`), by name.
    public static func candidates(in root: URL) -> [URL] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }
            .map { root.appendingPathComponent($0) }
            .filter { fm.fileExists(atPath: $0.appendingPathComponent(".git").path) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

/// The one RC folder list (docs/decisions/remote-control-servers.md). Written only by the menu bar app; the
/// command line reads it.
public final class RCFolderStore: @unchecked Sendable {
    public let file: URL
    private let lock = NSLock()

    public init(file: URL) { self.file = file }

    /// By name, the order the panel and `rota rc list` use.
    public func all() -> [RCFolder] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    public func contains(_ path: String) -> Bool { all().contains { $0.path == path } }

    /// Adds a folder after checking it is a git repository. Adding one already on the list changes nothing.
    @discardableResult
    public func add(_ folder: URL, now: Date = Date(), home: URL = Home.url) throws(RCFolderError) -> RCFolder {
        let path = Paths.canonical(folder)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { throw .notFound(path) }
        guard GitRepository.isRepository(URL(fileURLWithPath: path), home: home) else { throw .notRepository(path) }
        lock.lock(); defer { lock.unlock() }
        var folders = read()
        if let existing = folders.first(where: { $0.path == path }) { return existing }
        let added = RCFolder(path: path, addedAt: now.timeIntervalSince1970 * 1000)
        folders.append(added)
        write(folders)
        return added
    }

    public func remove(_ path: String) {
        lock.lock(); defer { lock.unlock() }
        write(read().filter { $0.path != path })
    }

    private func read() -> [RCFolder] {
        guard let data = try? Data(contentsOf: file), let folders = try? JSONDecoder().decode([RCFolder].self, from: data) else { return [] }
        return folders.sorted { nameOrder(($0.name, $0.path), ($1.name, $1.path)) }
    }

    private func write(_ folders: [RCFolder]) {
        if let data = try? JSONEncoder().encode(folders) { try? writePrivate(data, to: file) }
    }
}

/// Finds the folder a command names: a path (`~/x`, `/x`, `./x`), else a name under `~/code`, else a folder
/// relative to where the command runs.
public enum RCFolderQuery {
    public static func resolve(_ query: String, codeRoot: URL, workingDirectory: URL, home: URL = Home.url) -> URL {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed == "~" { return home }
        if trimmed.hasPrefix("~/") { return home.appendingPathComponent(String(trimmed.dropFirst(2))) }
        if trimmed.hasPrefix("/") { return URL(fileURLWithPath: trimmed) }
        if !trimmed.hasPrefix("."), !trimmed.contains("/") {
            let underCode = codeRoot.appendingPathComponent(trimmed)
            if FileManager.default.fileExists(atPath: underCode.path) { return underCode }
        }
        return workingDirectory.appendingPathComponent(trimmed)
    }

    /// A folder on the list a command names by name or path, for `rota rc off`.
    public static func onList(_ query: String, _ folders: [RCFolder], codeRoot: URL, workingDirectory: URL, home: URL = Home.url) -> RCFolder? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let path = Paths.canonical(resolve(trimmed, codeRoot: codeRoot, workingDirectory: workingDirectory, home: home))
        if let match = folders.first(where: { $0.path == path }) { return match }
        let byName = folders.filter { $0.name == trimmed }
        return byName.count == 1 ? byName[0] : nil
    }
}
