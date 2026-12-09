import Foundation
import Security

/// The Claude Code CLI's Keychain item ("Claude Code-credentials"). Besides the login it holds the
/// CLI's MCP server tokens, so only its `claudeAiOauth` entry is ever replaced.
public protocol CLICredentialStore: Sendable {
    /// The whole item as JSON, or nil when there is none.
    func read() throws -> Data?
    func write(_ data: Data) throws
    func delete() throws
}

/// rota's own Keychain items for saved CLI sign-ins, one per account id.
public protocol SecretStore: Sendable {
    func load(_ key: String) -> Data?
    func save(_ key: String, _ data: Data) throws
    func delete(_ key: String)
    /// Which keys exist, without reading any secret.
    func keys() -> Set<String>
}

/// Where the default CLI config lives (no `CLAUDE_CONFIG_DIR`).
public struct CLIPaths: Sendable {
    /// `~/.claude`
    public let configHome: URL
    /// `~/.claude.json`
    public let globalConfig: URL

    public init(configHome: URL, globalConfig: URL) { self.configHome = configHome; self.globalConfig = globalConfig }

    public static var live: CLIPaths {
        CLIPaths(configHome: Home.url.appendingPathComponent(".claude"), globalConfig: Home.url.appendingPathComponent(".claude.json"))
    }

    /// Claude Code's token-refresh locks, taken in this order (proper-lockfile directories, stale after 60 s).
    public var refreshLock: URL { configHome.appendingPathComponent(".oauth_refresh.lock") }
    public var legacyRefreshLock: URL { configHome.deletingLastPathComponent().appendingPathComponent(configHome.lastPathComponent + ".lock") }
    /// Claude Code's lock for `~/.claude.json` (stale after 10 s).
    public var configLock: URL { globalConfig.deletingLastPathComponent().appendingPathComponent(globalConfig.lastPathComponent + ".lock") }
}

/// Who the CLI is signed in as.
public enum CLIState: Equatable, Sendable {
    case signedOut
    case account(Identity)

    public var identity: Identity? { if case .account(let id) = self { return id }; return nil }
}

public enum CLIFollow: Equatable, Sendable {
    /// The CLI now uses the target account.
    case moved
    /// The CLI was already on the target account.
    case alreadyThere
    /// No CLI sign-in is saved for the target; the CLI was left as it was.
    case notSaved(cli: CLIState)
    /// Moving failed; the CLI was left as it was.
    case failed(String)
}

/// Saves each account's CLI sign-in and moves the CLI between them.
public final class CLIAccounts: @unchecked Sendable {
    public let paths: CLIPaths
    let credentials: CLICredentialStore
    let saved: SecretStore
    let store: AccountStore
    let lockTimeout: TimeInterval

    public init(paths: CLIPaths, credentials: CLICredentialStore, saved: SecretStore, store: AccountStore, lockTimeout: TimeInterval = 10) {
        self.paths = paths; self.credentials = credentials; self.saved = saved; self.store = store; self.lockTimeout = lockTimeout
    }

    static let loginKey = "claudeAiOauth", accountKey = "oauthAccount"

    /// From `~/.claude.json` only; reads no secret.
    public func current() -> CLIState {
        guard let account = readConfig()?[Self.accountKey] as? [String: Any] else { return .signedOut }
        return Self.identity(account).map(CLIState.account) ?? .signedOut
    }

    /// Saves the CLI's sign-in when it belongs to a saved account. Returns that account id.
    @discardableResult
    public func saveCurrent() -> String? { (try? capture()) ?? nil }

    /// Like `saveCurrent`, but a failed save throws: a switch must not replace a login it could not keep.
    func capture() throws -> String? {
        guard let config = readConfig(), let account = config[Self.accountKey] as? [String: Any],
              let identity = Self.identity(account),
              let saved = store.load(identity.account), saved.orgId == identity.org,
              let item = try? credentials.read(),
              let login = (try? JSONSerialization.jsonObject(with: item) as? [String: Any])?[Self.loginKey] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: [Self.loginKey: login, Self.accountKey: account], options: .sortedKeys)
        else { return nil }
        if self.saved.load(saved.accountId) != data { try self.saved.save(saved.accountId, data) }
        return saved.accountId
    }

    /// Which accounts have a saved CLI sign-in and when each ends. The account the CLI is on now is read from the
    /// sign-in the CLI uses, which a `/login` in a terminal may have renewed since rota last saved it.
    public func signIns() -> CLISignIns {
        let keys = saved.keys()
        var expiries: [String: Date] = [:]
        for id in keys { if let data = saved.load(id), let end = CLISignIn.expiresAt(data) { expiries[id] = end } }
        if let id = current().identity?.account, keys.contains(id), let live = try? credentials.read(),
           let end = CLISignIn.expiresAt(live) {
            expiries[id] = end
        }
        return CLISignIns(saved: keys, expiries: expiries)
    }

    public func hasSavedSignIn(_ accountId: String) -> Bool { saved.keys().contains(accountId) }
    public func accountsWithSavedSignIn() -> Set<String> { saved.keys() }

    /// Re-saves the outgoing CLI sign-in, then puts the target's in place under Claude Code's own locks,
    /// so a refresh in a running CLI cannot write the old account back.
    /// A saved sign-in that has ended (docs/specs/sign-in-needed/spec.md) counts as none: it is never put in the CLI.
    public func follow(_ target: SavedAccount, now: Date = Date()) -> CLIFollow {
        let state = current()
        guard let data = saved.load(target.accountId), CLISignIn.expiresAt(data).map({ $0 > now }) ?? true,
              let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let login = entry[Self.loginKey] as? [String: Any], let account = entry[Self.accountKey] as? [String: Any]
        else {
            saveCurrent()
            return .notSaved(cli: state)
        }
        if state.identity == target.identity {
            saveCurrent()
            return .alreadyThere
        }

        return underLocks {
            // Saved under the locks, so a refresh that finished while this waited is the token kept.
            do { _ = try capture() } catch {
                return .failed("CLI의 지금 로그인을 저장하지 못해 CLI는 그대로 두었습니다.")
            }
            return install(login: login, account: account).map(CLIFollow.failed) ?? .moved
        }
    }

    /// Runs `body` holding Claude Code's own locks, so a refresh in a running CLI cannot write over what it puts in place.
    private func underLocks(
        locked: String = "Claude Code가 로그인을 잠가 두고 있어 CLI는 그대로 두었습니다. 다시 전환해 주세요.", _ body: () -> CLIFollow
    ) -> CLIFollow {
        // The same order Claude Code takes them: the refresh lock, then the legacy one; then the config lock.
        let locks = [(paths.refreshLock, 60.0), (paths.legacyRefreshLock, 60.0), (paths.configLock, 10.0)]
        var held: [DirectoryLock] = []
        defer { held.reversed().forEach { $0.release() } }
        for (url, stale) in locks {
            guard let lock = DirectoryLock.acquire(url, stale: stale, timeout: lockTimeout) else {
                return .failed(locked)
            }
            held.append(lock)
        }
        return body()
    }

    /// Puts a login in the CLI's Keychain item and its account in `~/.claude.json`; the reason it could not, or nil.
    /// The caller holds Claude Code's locks.
    private func install(login: [String: Any], account: [String: Any]) -> String? {
        let previousItem: Data?
        do { previousItem = try credentials.read() } catch { return "CLI의 키체인 항목을 읽지 못했습니다." }
        var item: [String: Any] = [:]
        if let previousItem {
            // The item also holds the CLI's MCP tokens; one that cannot be read is never replaced.
            guard let parsed = (try? JSONSerialization.jsonObject(with: previousItem)) as? [String: Any] else {
                return "CLI의 키체인 항목 형식을 알 수 없어 건드리지 않았습니다."
            }
            item = parsed
        }
        guard var config = readConfig() else { return "~/.claude.json을 읽지 못했습니다." }
        item[Self.loginKey] = login
        config[Self.accountKey] = account
        do {
            try credentials.write(JSONSerialization.data(withJSONObject: item))
        } catch {
            return "CLI의 키체인 항목을 쓰지 못했습니다."
        }
        do {
            try writeConfig(config)
        } catch {
            // Put the item back as it was, removing it when the switch created it.
            if let previousItem { try? credentials.write(previousItem) } else { try? credentials.delete() }
            return "~/.claude.json을 쓰지 못했습니다."
        }
        return nil
    }

    /// A sign-in received for the account the CLI is on now also goes where the running CLI reads it, so it carries on
    /// past the old sign-in's end. The old one is not saved first: it is the one being replaced.
    func putInPlaceIfCurrent(_ entry: CLISignInEntry) throws {
        guard let identity = entry.identity, current().identity == identity else { return }
        let locked = "Claude Code가 로그인을 잠가 두고 있어 받은 CLI 로그인을 넣지 못했습니다. 다시 로그인해 주세요."
        if case .failed(let reason) = underLocks(locked: locked, {
            // Another sign-in may have moved the CLI while this waited for the locks: that one stays.
            guard current().identity == identity else { return .alreadyThere }
            return install(login: entry.login, account: entry.account).map(CLIFollow.failed) ?? .moved
        }) {
            throw RotaError(reason)
        }
    }

    public func forget(_ accountId: String) { saved.delete(accountId) }

    // MARK: files

    static func identity(_ account: [String: Any]) -> Identity? {
        guard let id = account["accountUuid"] as? String, let org = account["organizationUuid"] as? String else { return nil }
        return Identity(account: id, org: org)
    }

    private func readConfig() -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(contentsOf: paths.globalConfig))) as? [String: Any]
    }

    private func writeConfig(_ config: [String: Any]) throws { try ClaudeConfigFile.write(config, to: paths.globalConfig) }
}

/// Writes Claude Code's `~/.claude.json` as a whole. Callers hold Claude Code's config lock.
enum ClaudeConfigFile {
    /// Keeps the file's permissions; written to a temp file and renamed.
    static func write(_ config: [String: Any], to file: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int ?? 0o600
        let temp = file.deletingLastPathComponent().appendingPathComponent("\(file.lastPathComponent).rota-\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: mode]) else {
            throw RotaError("~/.claude.json을 쓰지 못했습니다.")
        }
        guard rename(temp.path, file.path) == 0 else {
            try? FileManager.default.removeItem(at: temp)
            throw RotaError("~/.claude.json을 바꾸지 못했습니다.")
        }
    }
}

/// A lock Claude Code understands: a directory created with mkdir (npm proper-lockfile). One left by a
/// process that died is taken over once its modification time is older than `stale`.
final class DirectoryLock {
    let url: URL
    private init(_ url: URL) { self.url = url }

    static func acquire(_ url: URL, stale: TimeInterval, timeout: TimeInterval) -> DirectoryLock? {
        let deadline = Date().addingTimeInterval(timeout)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        while true {
            if mkdir(url.path, 0o755) == 0 { return DirectoryLock(url) }
            guard errno == EEXIST else { return nil }
            if let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
               Date().timeIntervalSince(modified) > stale {
                rmdir(url.path)
                continue
            }
            guard Date() < deadline else { return nil }
            usleep(100_000)
        }
    }

    func release() { rmdir(url.path) }
}

// MARK: live stores

/// The CLI's own Keychain item, read and written through `/usr/bin/security` as Claude Code does,
/// so the item's access list (which trusts `security`) never prompts. Writes go through stdin when they fit.
public struct SecurityCLICredentials: CLICredentialStore {
    public let service: String
    public let account: String

    public init(service: String = "Claude Code-credentials", account: String = NSUserName()) {
        self.service = service; self.account = account
    }

    public func read() throws -> Data? {
        let result = try Self.run(["find-generic-password", "-a", account, "-s", service, "-w"])
        if result.status == 44 { return nil }
        guard result.status == 0 else { throw RotaError("CLI의 키체인 항목을 읽지 못했습니다(\(result.status)).") }
        var output = result.output
        while output.last == 0x0A { output.removeLast() }
        return Self.decode(output)
    }

    /// `security -w` prints the value itself, or hex when it holds bytes it deems unprintable.
    static func decode(_ output: Data) -> Data {
        guard output.first != UInt8(ascii: "{"), output.count % 2 == 0,
              let text = String(data: output, encoding: .ascii), text.allSatisfy(\.isHexDigit) else { return output }
        var bytes = Data(capacity: output.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return output }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    public func delete() throws {
        let result = try Self.run(["delete-generic-password", "-a", account, "-s", service])
        guard result.status == 0 || result.status == 44 else {
            throw RotaError("CLI의 키체인 항목을 지우지 못했습니다(\(result.status)).")
        }
    }

    public func write(_ data: Data) throws {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let line = "add-generic-password -U -a \"\(account)\" -s \"\(service)\" -X \(hex)\n"
        // `security -i` reads one line of at most 4096 bytes; larger items go through arguments, as Claude Code does.
        let result = line.utf8.count < 4000
            ? try Self.run(["-i"], input: Data(line.utf8))
            : try Self.run(["add-generic-password", "-U", "-a", account, "-s", service, "-X", hex])
        guard result.status == 0 else { throw RotaError("CLI의 키체인 항목을 쓰지 못했습니다(\(result.status)).") }
    }

    static func run(_ arguments: [String], input: Data? = nil) throws -> (status: Int32, output: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        let out = Pipe(), inPipe = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = input == nil ? FileHandle.nullDevice : inPipe
        try process.run()
        if let input {
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
        }
        let output = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }
}

/// rota's own Keychain items, created by the app, so the app reads them without a prompt.
public struct KeychainSecrets: SecretStore {
    public let service: String
    public init(service: String = KeychainSecrets.rotaService) { self.service = service }

    public static let rotaService = "rota CLI sign-in"

    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }

    public func load(_ key: String) -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess ? item as? Data : nil
    }

    public func save(_ key: String, _ data: Data) throws {
        let status = SecItemUpdate(query(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(key)
            q[kSecValueData as String] = data
            q[kSecAttrLabel as String] = service
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw RotaError("CLI 로그인을 저장하지 못했습니다.") }
        } else if status != errSecSuccess {
            throw RotaError("CLI 로그인을 저장하지 못했습니다(\(status)).")
        }
    }

    public func delete(_ key: String) { SecItemDelete(query(key) as CFDictionary) }

    public func keys() -> Set<String> {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var items: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &items) == errSecSuccess, let list = items as? [[String: Any]] else { return [] }
        return Set(list.compactMap { $0[kSecAttrAccount as String] as? String })
    }
}

/// A saved CLI sign-in as rota stores it: `{"claudeAiOauth": …, "oauthAccount": …}`.
struct CLISignInEntry {
    let login: [String: Any]
    let account: [String: Any]

    init?(data: Data) {
        guard let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let login = entry[CLIAccounts.loginKey] as? [String: Any],
              let account = entry[CLIAccounts.accountKey] as? [String: Any] else { return nil }
        self.login = login; self.account = account
    }

    var identity: Identity? { CLIAccounts.identity(account) }
}
