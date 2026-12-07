import Foundation

/// Where Claude Desktop Baton 0.9.0 keeps its saved accounts. rota only reads them.
public struct BatonPaths: Sendable {
    /// One `<accountId>.json` per account, in the same format rota saves (`SavedAccount`).
    public let accountsDir: URL
    public init(accountsDir: URL) { self.accountsDir = accountsDir }

    public static var live: BatonPaths {
        BatonPaths(accountsDir: Home.url.appendingPathComponent("Library/Application Support/Claude Desktop Baton/accounts"))
    }

    /// Claude Desktop Baton's bundle identifier, to tell whether it is running.
    public static let bundleId = "com.toycrane.claude-desktop-baton"
}

public struct BatonImportReport: Equatable, Sendable {
    /// Accounts whose Desktop sign-in was copied into rota (new, or newer than rota's copy).
    public var desktop = 0
    /// Accounts whose CLI sign-in was copied into rota.
    public var cli = 0
    /// Accounts found in Baton.
    public var found = 0
    public init(desktop: Int = 0, cli: Int = 0, found: Int = 0) { self.desktop = desktop; self.cli = cli; self.found = found }
}

/// Copies Claude Desktop Baton's saved accounts into rota (docs/decisions/product-scope.md).
/// Baton's files and Keychain items are only read, never changed.
public enum BatonImport {
    /// Baton's saved accounts, by name. Reads no Keychain item.
    public static func accounts(_ baton: BatonPaths) -> [SavedAccount] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: baton.accountsDir.path)) ?? []
        let accounts = names.filter { $0.hasSuffix(".json") }.compactMap { name -> SavedAccount? in
            guard let data = try? Data(contentsOf: baton.accountsDir.appendingPathComponent(name)),
                  let account = try? JSONDecoder().decode(SavedAccount.self, from: data),
                  "\(account.accountId).json" == name else { return nil }
            return account
        }
        return sortedByName(accounts)
    }

    /// Each Baton account's Desktop sign-in goes into rota unless rota holds a newer copy, and its CLI
    /// sign-in unless rota already has one: rota's own may have been refreshed since.
    public static func run(from baton: BatonPaths, batonSecrets: SecretStore, into store: AccountStore,
                           secrets: SecretStore) -> BatonImportReport {
        var report = BatonImportReport()
        let found = accounts(baton)
        report.found = found.count
        let batonKeys = batonSecrets.keys()
        var rotaKeys = secrets.keys()
        for account in found {
            let existing = store.load(account.accountId)
            if existing == nil || existing!.savedAt < account.savedAt {
                var copy = account
                copy.email = account.email ?? existing?.email
                copy.orgName = account.orgName ?? existing?.orgName
                copy.addedAt = existing?.addedAt ?? account.addedAt
                if (try? store.save(copy)) != nil { report.desktop += 1 }
            }
            guard store.load(account.accountId) != nil, batonKeys.contains(account.accountId),
                  !rotaKeys.contains(account.accountId), let data = batonSecrets.load(account.accountId),
                  CLISignInEntry(data: data)?.identity == account.identity else { continue }
            if (try? secrets.save(account.accountId, data)) != nil {
                report.cli += 1
                rotaKeys.insert(account.accountId)
            }
        }
        return report
    }
}

/// A saved CLI sign-in as Baton and rota store it: `{"claudeAiOauth": …, "oauthAccount": …}`.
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
