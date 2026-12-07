import Foundation

/// A temporary Claude Code config folder that receives one account's CLI sign-in
/// (docs/decisions/cli-sign-in.md). `claude auth login` runs with `CLAUDE_CONFIG_DIR` set to it,
/// so the CLI sign-in in use (the default Keychain item and `~/.claude.json`) is never touched.
public struct TemporaryCLIConfig: Sendable {
    public let dir: URL

    public init(dir: URL) { self.dir = dir }

    /// A new, empty, private folder under `parent`.
    public static func make(in parent: URL) throws -> TemporaryCLIConfig {
        let dir = parent.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: false)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return TemporaryCLIConfig(dir: dir)
    }

    /// The path exactly as handed to Claude Code; its Keychain item name is derived from this string.
    public var path: String { dir.path.precomposedStringWithCanonicalMapping }

    /// Claude Code names the Keychain item of a `CLAUDE_CONFIG_DIR` folder after the first 8 hex
    /// digits of the folder path's SHA-256 (observed in Claude Code 2.1.335).
    public var keychainService: String {
        let digest = CookieCrypto.sha256(Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return "Claude Code-credentials-\(digest.prefix(8))"
    }

    /// `$CLAUDE_CONFIG_DIR/.claude.json`, where the folder's `oauthAccount` lands.
    public var globalConfig: URL { dir.appendingPathComponent(".claude.json") }
    /// Where Claude Code writes the login instead when the Keychain cannot be used.
    public var plaintextCredentials: URL { dir.appendingPathComponent(".credentials.json") }

    /// The environment for `claude auth login`: this folder for both config and secure storage, and none of
    /// the variables that would make Claude Code use another credential.
    public func environment(base: [String: String]) -> [String: String] {
        var env = base
        for key in ["CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_ENTRYPOINT",
                    "CLAUDECODE", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"] {
            env[key] = nil
        }
        env["CLAUDE_CONFIG_DIR"] = path
        env["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = path
        env["NO_COLOR"] = "1"
        return env
    }

    /// The arguments for the sign-in, with the account's email filled in on the login page when known.
    public static func loginArguments(email: String?) -> [String] {
        var arguments = ["auth", "login", "--claudeai"]
        if let email, !email.isEmpty { arguments += ["--email", email] }
        return arguments
    }

    /// The received sign-in in the shape rota saves (`claudeAiOauth` and `oauthAccount`), once it is
    /// checked to belong to `expected`.
    public func harvest(credentials: CLICredentialStore, expected: SavedAccount) throws -> Data {
        var item: Data?
        do { item = try credentials.read() } catch { item = nil }
        if item == nil { item = try? Data(contentsOf: plaintextCredentials) }
        guard let item, let parsed = (try? JSONSerialization.jsonObject(with: item)) as? [String: Any],
              let login = parsed[CLIAccounts.loginKey] as? [String: Any], !login.isEmpty else {
            throw RotaError("받은 CLI 로그인을 찾지 못했습니다. 다시 시도해 주세요.")
        }
        guard let config = (try? JSONSerialization.jsonObject(with: Data(contentsOf: globalConfig))) as? [String: Any],
              let account = config[CLIAccounts.accountKey] as? [String: Any], let identity = CLIAccounts.identity(account) else {
            throw RotaError("받은 CLI 로그인의 계정 정보를 찾지 못했습니다. 다시 시도해 주세요.")
        }
        guard identity == expected.identity else {
            let other = (account["emailAddress"] as? String).map { "\($0)(으)로 " } ?? "다른 계정으로 "
            throw RotaError("브라우저에서 \(other)로그인했습니다. 이 계정으로 다시 로그인해 주세요.")
        }
        return try JSONSerialization.data(withJSONObject: [CLIAccounts.loginKey: login, CLIAccounts.accountKey: account],
                                          options: .sortedKeys)
    }

    /// Removes the folder and its Keychain item. The received tokens stay valid: nothing is revoked.
    public func remove(credentials: CLICredentialStore) {
        try? credentials.delete()
        try? FileManager.default.removeItem(at: dir)
    }
}

/// What `claude auth login` prints, read without a terminal (observed in Claude Code 2.1.335):
/// "Opening browser to sign in…", "If the browser didn't open, visit:", the URL, then
/// "Paste code here if prompted > ". A code typed on stdin finishes a sign-in the browser could not
/// hand back; "Login successful." and exit 0 end it, "Couldn't log in: …" on stderr and exit 1 fail it.
public enum CLILoginOutput {
    /// The output with terminal escape sequences removed (hyperlinks wrap the URL in OSC 8).
    public static func plain(_ text: String) -> String {
        var result = text
        for pattern in [#"\u001B\][^\u0007\u001B]*(\u0007|\u001B\\)"#, #"\u001B\[[0-9;?]*[ -/]*[@-~]"#, #"\u001B[@-Z\\-_]"#] {
            result = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return result
    }

    /// The sign-in address, the first https URL printed.
    public static func signInURL(in text: String) -> URL? {
        let clean = plain(text)
        guard let range = clean.range(of: #"https://[^\s<>"']+"#, options: .regularExpression) else { return nil }
        return URL(string: String(clean[range]))
    }

    /// Whether Claude Code is waiting for a pasted code.
    public static func asksForCode(_ text: String) -> Bool { plain(text).contains("Paste code here") }

    /// The reason a sign-in failed, without the "Couldn't log in: " prefix.
    public static func failure(in text: String) -> String? {
        for line in plain(text).split(whereSeparator: \.isNewline) {
            if let range = line.range(of: "Couldn't log in: ") { return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    /// The code a person typed, trimmed, as one line for stdin; nil when it is empty or spans lines.
    public static func codeLine(_ code: String) -> String? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isNewline) else { return nil }
        return trimmed + "\n"
    }
}

/// Finds the `claude` command for a GUI app, whose PATH lacks the user's shell setup.
public enum ClaudeCodeLocator {
    public static func find(home: URL = Home.url, environment: [String: String] = ProcessInfo.processInfo.environment,
                            isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> URL? {
        var candidates = (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/claude" }
        candidates += [home.appendingPathComponent(".local/bin/claude").path,
                       home.appendingPathComponent(".claude/local/claude").path,
                       "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        return candidates.first(where: isExecutable).map { URL(fileURLWithPath: $0) }
    }
}

extension CLIAccounts {
    /// Saves a CLI sign-in received for `accountId` in a temporary config folder.
    public func saveReceived(_ accountId: String, _ data: Data) throws {
        guard store.load(accountId) != nil, let entry = CLISignInEntry(data: data),
              entry.identity == store.load(accountId)?.identity else {
            throw RotaError("받은 CLI 로그인이 이 계정의 것이 아닙니다.")
        }
        try saved.save(accountId, data)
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
