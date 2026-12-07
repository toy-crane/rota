import Foundation

/// A folder the person added to the RC folder list: while it is on, rota keeps a Remote Control server running for it.
public struct RCFolder: Codable, Equatable, Sendable, Identifiable {
    /// Absolute, symlinks resolved, as a process's working folder reads.
    public let path: String
    public var addedAt: Double
    /// Off keeps the folder on the list with no server.
    public var isOn: Bool

    public init(path: String, addedAt: Double, isOn: Bool = true) { self.path = path; self.addedAt = addedAt; self.isOn = isOn }

    enum CodingKeys: String, CodingKey { case path, addedAt, isOn }

    /// Lists written before folders could be off hold only folders that were on.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = try values.decode(String.self, forKey: .path)
        addedAt = try values.decode(Double.self, forKey: .addedAt)
        isOn = try values.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
    }

    public var id: String { path }
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

public enum RCFolderError: Error, Equatable, Sendable {
    case notFound(String)
    case notRepository(String)
    /// `--trust` could not write the folder's trust; the folder was not turned on.
    case trust(FolderTrustError)

    public var message: String {
        switch self {
        case .trust(let error): return error.message
        case .notFound(let path): return "\(Paths.tilde(path)) 폴더를 찾지 못했습니다."
        case .notRepository(let path):
            return "\(Paths.tilde(path))은(는) git 저장소가 아닙니다. git 저장소만 넣을 수 있습니다."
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
}

/// The one RC folder list (docs/decisions/remote-control-servers.md): only folders the person added, empty at first.
/// Written only by the menu bar app; the command line reads it.
public final class RCFolderStore: @unchecked Sendable {
    public let file: URL
    private let lock = NSLock()

    public init(file: URL) { self.file = file }

    /// By name, the order the panel and `rota rc list` use.
    public func all() -> [RCFolder] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    /// The folders that are on: the ones with a server.
    public func active() -> [RCFolder] { all().filter(\.isOn) }

    public func contains(_ path: String) -> Bool { all().contains { $0.path == path } }

    /// Adds a folder, on, after checking it is a git repository. A folder already on the list is turned on without
    /// the check; its server's state then says what is wrong with it.
    @discardableResult
    public func add(_ folder: URL, now: Date = Date(), home: URL = Home.url) throws(RCFolderError) -> RCFolder {
        let path = Paths.canonical(folder)
        if let listed = turnOn(path) { return listed }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { throw .notFound(path) }
        guard GitRepository.isRepository(URL(fileURLWithPath: path), home: home) else { throw .notRepository(path) }
        lock.lock(); defer { lock.unlock() }
        var folders = read()
        if let index = folders.firstIndex(where: { $0.path == path }) {
            if !folders[index].isOn { folders[index].isOn = true; write(folders) }
            return folders[index]
        }
        let added = RCFolder(path: path, addedAt: now.timeIntervalSince1970 * 1000)
        folders.append(added)
        write(folders)
        return added
    }

    /// Turns a listed folder on; nil when it is not listed.
    private func turnOn(_ path: String) -> RCFolder? {
        lock.lock(); defer { lock.unlock() }
        var folders = read()
        guard let index = folders.firstIndex(where: { $0.path == path }) else { return nil }
        if !folders[index].isOn { folders[index].isOn = true; write(folders) }
        return folders[index]
    }

    /// Turns a listed folder off; it stays on the list.
    public func turnOff(_ path: String) {
        lock.lock(); defer { lock.unlock() }
        var folders = read()
        guard let index = folders.firstIndex(where: { $0.path == path }), folders[index].isOn else { return }
        folders[index].isOn = false
        write(folders)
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

/// Finds the folder a command names: a path (`~/x`, `/x`, or relative to where the command runs). No folder is
/// looked for under a fixed root.
public enum RCFolderQuery {
    public static func resolve(_ query: String, workingDirectory: URL, home: URL = Home.url) -> URL {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed == "~" { return home }
        if trimmed.hasPrefix("~/") { return home.appendingPathComponent(String(trimmed.dropFirst(2))) }
        if trimmed.hasPrefix("/") { return URL(fileURLWithPath: trimmed) }
        return workingDirectory.appendingPathComponent(trimmed)
    }

    /// A folder on the list a command names by path, or by name when one listed folder has it.
    public static func onList(_ query: String, _ folders: [RCFolder], workingDirectory: URL, home: URL = Home.url) -> RCFolder? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let path = Paths.canonical(resolve(trimmed, workingDirectory: workingDirectory, home: home))
        if let match = folders.first(where: { $0.path == path }) { return match }
        let byName = folders.filter { $0.name == trimmed }
        return byName.count == 1 ? byName[0] : nil
    }
}
