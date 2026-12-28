import Foundation

/// The home folder every live file path hangs from. `ROTA_HOME` re-roots the file paths at a fixture
/// folder, so `rota accounts` and `rota status` can be tried on fixture accounts. Keychain items are not
/// re-rooted (`usage` still reads Claude Safe Storage), and `switch` still launches the installed app.
public enum Home {
    public static var url: URL {
        if let override = ProcessInfo.processInfo.environment["ROTA_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}

/// Where Claude Desktop keeps what this app reads and swaps. Undocumented; observed in Claude Desktop 2.16.
public struct ClaudePaths: Sendable {
    public let dataDir: URL
    public let log: URL
    /// Claude Code conversations, shared by every account: <project>/<cliSessionId>.jsonl.
    public let projects: URL
    /// Claude Code's registry of running sessions, one file per process: <pid>.json.
    public let cliSessions: URL

    public var config: URL { dataDir.appendingPathComponent("config.json") }
    public var cookies: URL { dataDir.appendingPathComponent("Cookies") }
    public var sessionsRoot: URL { dataDir.appendingPathComponent("claude-code-sessions") }

    public init(dataDir: URL, log: URL,
                projects: URL = Home.url.appendingPathComponent(".claude/projects"),
                cliSessions: URL = Home.url.appendingPathComponent(".claude/sessions")) {
        self.dataDir = dataDir
        self.log = log
        self.projects = projects
        self.cliSessions = cliSessions
    }

    public static var live: ClaudePaths {
        ClaudePaths(dataDir: Home.url.appendingPathComponent("Library/Application Support/Claude"),
                    log: Home.url.appendingPathComponent("Library/Logs/Claude/main.log"))
    }

    /// The folder Claude holds in memory for this account and organization.
    public func sessionFolder(_ identity: Identity) -> URL {
        sessionsRoot.appendingPathComponent(identity.account).appendingPathComponent(identity.org)
    }
}

/// rota's own files.
public struct AppPaths: Sendable {
    public let root: URL
    public var accountsDir: URL { root.appendingPathComponent("accounts") }
    public var previousSignIn: URL { root.appendingPathComponent("previous.json") }
    public var staging: URL { root.appendingPathComponent("staging") }
    public var trash: URL { root.appendingPathComponent("trash") }
    /// Usage last fetched per account, shared with the command line. No credentials.
    public var usageCache: URL { root.appendingPathComponent("usage.json") }
    /// Where the menu bar app listens for switches asked for on the command line.
    public var controlSocket: URL { root.appendingPathComponent("control.sock") }

    /// The RC folder list.
    public var rcFolders: URL { root.appendingPathComponent("rc-folders.json") }
    /// rota's record of each folder's server, so a restarted rota takes them back.
    public var rcServers: URL { root.appendingPathComponent("rc-servers.json") }
    /// The conversations rota reopened after a switch.
    public var rcCarried: URL { root.appendingPathComponent("rc-carried.json") }
    /// What servers and reopened conversations print.
    public var rcLogs: URL { root.appendingPathComponent("rc-logs") }
    /// This Mac's automatic-switch setting and what it last did.
    public var keeper: URL { root.appendingPathComponent("keeper.json") }
    /// The sign-in expiry notices already sent.
    public var signInNotices: URL { root.appendingPathComponent("sign-in-notices.json") }

    public init(root: URL) { self.root = root }

    /// Temporary Claude Code config folders for receiving an added account's CLI sign-in; each is removed after use.
    public var cliSignInDir: URL { root.appendingPathComponent("cli-sign-in") }

    /// `rota run`: one folder per account with its own Claude Code config and login.
    public var runDir: URL { root.appendingPathComponent("run") }

    public init(home: URL) { root = home.appendingPathComponent("Library/Application Support/rota") }

    public static var live: AppPaths { AppPaths(home: Home.url) }

    public func syncLocations(_ claude: ClaudePaths) -> SyncLocations {
        SyncLocations(sessionsRoot: claude.sessionsRoot, stagingDir: staging, trashDir: trash)
    }
}

public struct RotaError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

// MARK: identity

public struct Identity: Equatable, Sendable, Hashable {
    public let account: String
    public let org: String
    public init(account: String, org: String) { self.account = account; self.org = org }
}

/// Claude Desktop logs this line each time an account finishes loading its Code sessions.
public enum ClaudeLog {
    static let initLine = try! NSRegularExpression(
        pattern: #"\[LocalSessionManager\] Initialization succeeded — accountId=([0-9a-f-]{36}), orgId=([0-9a-f-]{36})"#)

    public static func lastIdentity(in text: String) -> Identity? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = initLine.matches(in: text, range: range).last,
              let account = Range(match.range(at: 1), in: text),
              let org = Range(match.range(at: 2), in: text) else { return nil }
        return Identity(account: String(text[account]), org: String(text[org]))
    }

    public static func size(_ log: URL) -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: log.path))?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// The account loaded after `offset`: used to confirm the account Claude opens after a relaunch.
    public static func identity(in log: URL, after offset: UInt64) -> Identity? {
        guard let handle = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd() else { return nil }
        return lastIdentity(in: String(decoding: data, as: UTF8.self))
    }

    /// The account Claude loaded most recently.
    public static func current(_ log: URL, tailBytes: UInt64 = 512 * 1024) -> Identity? {
        let size = size(log)
        if let found = identity(in: log, after: size > tailBytes ? size - tailBytes : 0) { return found }
        return size > tailBytes ? identity(in: log, after: 0) : nil
    }
}

// MARK: sign-in

/// One SQLite value, kept exactly. Integers as strings: cookie timestamps exceed 2^53.
public enum CookieValue: Codable, Equatable, Sendable {
    case integer(String), real(String), text(String), blob(Data), null

    private enum Key: String, CodingKey { case i, r, s, b, n }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        if let v = try c.decodeIfPresent(String.self, forKey: .i) { self = .integer(v) }
        else if let v = try c.decodeIfPresent(String.self, forKey: .r) { self = .real(v) }
        else if let v = try c.decodeIfPresent(String.self, forKey: .s) { self = .text(v) }
        else if let v = try c.decodeIfPresent(Data.self, forKey: .b) { self = .blob(v) }
        else { self = .null }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .integer(let v): try c.encode(v, forKey: .i)
        case .real(let v): try c.encode(v, forKey: .r)
        case .text(let v): try c.encode(v, forKey: .s)
        case .blob(let v): try c.encode(v, forKey: .b)
        case .null: try c.encode(true, forKey: .n)
        }
    }
    public var text: String? { if case .text(let v) = self { return v }; return nil }
    public var blob: Data? { if case .blob(let v) = self { return v }; return nil }
}

public typealias CookieRow = [String: CookieValue]

/// Everything that makes Claude Desktop signed in as one account, still encrypted as Claude stored it.
public struct SignIn: Codable, Equatable, Sendable {
    public static let configKeys = ["oauth:tokenCache", "oauth:tokenCacheV2", "lastKnownAccountUuid"]
    static let hosts = ["claude.ai", ".claude.ai"]

    public var config: [String: String]
    public var cookieSchema: Int
    public var cookies: [CookieRow]

    public init(config: [String: String], cookieSchema: Int, cookies: [CookieRow]) {
        self.config = config
        self.cookieSchema = cookieSchema
        self.cookies = cookies
    }

    public var accountId: String? { config["lastKnownAccountUuid"] }
    public var hasTokens: Bool { config["oauth:tokenCacheV2"] != nil || config["oauth:tokenCache"] != nil }
    public var hasSessionKey: Bool { cookies.contains { $0["name"]?.text == "sessionKey" } }

    /// An empty sign-in with the same cookie format: Claude opens signed out.
    public func signedOut() -> SignIn { SignIn(config: [:], cookieSchema: cookieSchema, cookies: []) }
}

/// Reads and replaces Claude's sign-in. Writes only while Claude is closed.
public enum SignInStore {
    public static func read(_ paths: ClaudePaths) throws -> SignIn {
        guard let config = (try? JSONSerialization.jsonObject(with: Data(contentsOf: paths.config))) as? [String: Any] else {
            throw RotaError("Claude의 설정 파일을 읽지 못했습니다.")
        }
        let db = try SQLite(paths.cookies, write: false)
        let hosts = SignIn.hosts.map { "'\($0)'" }.joined(separator: ",")
        let cookies = try db.rows("SELECT * FROM cookies WHERE host_key IN (\(hosts)) ORDER BY host_key, name, path")
        return SignIn(config: config.compactMapValues { $0 as? String }.filter { SignIn.configKeys.contains($0.key) },
                      cookieSchema: try db.schemaVersion(), cookies: cookies)
    }

    /// Puts `replacement` in place: cookies in one transaction, then the three config entries.
    /// A config failure puts the previous cookies back.
    public static func replace(with replacement: SignIn, _ paths: ClaudePaths) throws {
        let current = try read(paths)
        try writeCookies(replacement, paths)
        do {
            try writeConfig(replacement.config, paths)
        } catch {
            try? writeCookies(current, paths)
            throw error
        }
    }

    static func writeCookies(_ signIn: SignIn, _ paths: ClaudePaths) throws {
        let db = try SQLite(paths.cookies, write: true)
        guard try db.schemaVersion() == signIn.cookieSchema else {
            throw RotaError("이 계정을 저장한 뒤 Claude의 쿠키 형식이 바뀌었습니다. 설정 창에서 이 계정을 다시 추가해 주세요.")
        }
        let columns = Set(try db.rows("PRAGMA table_info(cookies)").compactMap { $0["name"]?.text })
        guard signIn.cookies.allSatisfy({ Set($0.keys).isSubset(of: columns) }) else {
            throw RotaError("이 계정을 저장한 뒤 Claude의 쿠키 형식이 바뀌었습니다. 설정 창에서 이 계정을 다시 추가해 주세요.")
        }
        let hosts = SignIn.hosts.map { "'\($0)'" }.joined(separator: ",")
        try db.transaction {
            try db.execute("DELETE FROM cookies WHERE host_key IN (\(hosts))")
            for row in signIn.cookies { try db.insert(into: "cookies", row) }
        }
    }

    /// Replaces only the sign-in entries and keeps every other setting; written to a temp file and renamed.
    static func writeConfig(_ entries: [String: String], _ paths: ClaudePaths) throws {
        guard var config = (try? JSONSerialization.jsonObject(with: Data(contentsOf: paths.config))) as? [String: Any] else {
            throw RotaError("Claude의 설정 파일을 읽지 못했습니다.")
        }
        for key in SignIn.configKeys { config[key] = entries[key] }
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
        let mode = (try? FileManager.default.attributesOfItem(atPath: paths.config.path))?[.posixPermissions] as? Int ?? 0o600
        let temp = paths.dataDir.appendingPathComponent(".config.json.\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: mode]) else {
            throw RotaError("Claude의 설정 파일을 쓰지 못했습니다.")
        }
        guard Darwin.rename(temp.path, paths.config.path) == 0 else {
            try? FileManager.default.removeItem(at: temp)
            throw RotaError("Claude의 설정 파일을 바꾸지 못했습니다.")
        }
    }
}
