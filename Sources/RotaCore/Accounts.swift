import Foundation

public struct SavedAccount: Codable, Equatable, Sendable, Identifiable {
    public let accountId: String
    public let orgId: String
    public var email: String?
    public var orgName: String?
    /// Milliseconds since 1970; changes whenever the sign-in is saved again.
    public var savedAt: Double
    /// When the account was first saved; sets its place in the list. Missing in older files, which fall back to `savedAt`.
    public var addedAt: Double?
    public var signIn: SignIn
    /// Milliseconds since 1970 when a switch to this account found that Claude did not take the saved sign-in.
    /// Saving the sign-in again builds a new value without it, which clears it.
    public var signInRejectedAt: Double?

    public var id: String { accountId }
    public var identity: Identity { Identity(account: accountId, org: orgId) }

    public init(accountId: String, orgId: String, email: String? = nil, orgName: String? = nil,
                savedAt: Double, addedAt: Double? = nil, signIn: SignIn, signInRejectedAt: Double? = nil) {
        self.accountId = accountId
        self.orgId = orgId
        self.email = email
        self.orgName = orgName
        self.savedAt = savedAt
        self.addedAt = addedAt
        self.signIn = signIn
        self.signInRejectedAt = signInRejectedAt
    }
}

/// One private file per account. The sign-in inside stays encrypted with Claude's own key.
public final class AccountStore: @unchecked Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths) { self.paths = paths }

    func file(_ accountId: String) -> URL { paths.accountsDir.appendingPathComponent("\(accountId).json") }

    public func save(_ account: SavedAccount) throws {
        guard SessionSync.match(SessionSync.uuidName, account.accountId) != nil else { throw RotaError("계정 ID가 올바르지 않습니다.") }
        var account = account
        account.addedAt = account.addedAt ?? load(account.accountId)?.addedAt ?? account.savedAt
        try writePrivate(JSONEncoder().encode(account), to: file(account.accountId))
    }

    public func load(_ accountId: String) -> SavedAccount? {
        guard SessionSync.match(SessionSync.uuidName, accountId) != nil,
              let data = try? Data(contentsOf: file(accountId)) else { return nil }
        return try? JSONDecoder().decode(SavedAccount.self, from: data)
    }

    /// Saved accounts in the order they were first saved.
    public func all() -> [SavedAccount] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.accountsDir.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.compactMap { load(String($0.dropLast(5))) }
            .sorted { ($0.addedAt ?? $0.savedAt, $0.accountId) < ($1.addedAt ?? $1.savedAt, $1.accountId) }
    }

    /// Records that Claude did not take this account's saved sign-in; it stays until the sign-in is saved again.
    public func markRejected(_ accountId: String, at date: Date) throws {
        guard var account = load(accountId) else { return }
        account.signInRejectedAt = date.timeIntervalSince1970 * 1000
        try save(account)
    }

    public func remove(_ accountId: String) throws {
        guard SessionSync.match(SessionSync.uuidName, accountId) != nil else { return }
        try? FileManager.default.removeItem(at: file(accountId))
    }
}

/// The name shown for each account, "ODD · toycrane1": its organization ("개인" for Claude's default
/// personal organization) and the local part of its email. The start of the account id is appended
/// when two names would still match.
public func displayNames(_ accounts: [SavedAccount]) -> [String: String] {
    func localPart(_ email: String) -> String { String(email.split(separator: "@").first ?? Substring(email)) }
    func base(_ a: SavedAccount) -> String {
        var org: String?
        if let name = a.orgName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            org = name.hasSuffix("'s Organization") || name.hasSuffix("’s Organization") ? "개인" : name
        }
        let person = a.email.map(localPart).flatMap { $0.isEmpty ? nil : $0 }
        switch (org, person) {
        case let (org?, person?): return "\(org) · \(person)"
        case let (org?, nil): return org
        case let (nil, person?): return person
        default: return "계정 \(a.accountId.prefix(8))"
        }
    }
    let bases = Dictionary(uniqueKeysWithValues: accounts.map { ($0.accountId, base($0)) })
    var counts: [String: Int] = [:]
    for name in bases.values { counts[name, default: 0] += 1 }
    var names: [String: String] = [:]
    for a in accounts {
        let name = bases[a.accountId]!
        names[a.accountId] = counts[name]! > 1 ? "\(name) · \(a.accountId.prefix(8))" : name
    }
    return names
}

/// Finder-style name order: case-insensitive, numbers compared by value ("toycrane 2" before "toycrane 10").
/// Ties (which display names rule out) fall back to the account id so the order is stable.
public func nameOrder(_ a: (name: String, id: String), _ b: (name: String, id: String)) -> Bool {
    switch a.name.localizedStandardCompare(b.name) {
    case .orderedAscending: return true
    case .orderedDescending: return false
    case .orderedSame: return a.id < b.id
    }
}

/// Accounts by display name, the order the panel, the settings window, and `accounts` use.
public func sortedByName(_ accounts: [SavedAccount]) -> [SavedAccount] {
    let names = displayNames(accounts)
    return accounts.sorted { nameOrder((names[$0.accountId] ?? "", $0.accountId), (names[$1.accountId] ?? "", $1.accountId)) }
}

func writePrivate(_ data: Data, to url: URL) throws {
    let fm = FileManager.default
    let dir = url.deletingLastPathComponent()
    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try data.write(to: url, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}
