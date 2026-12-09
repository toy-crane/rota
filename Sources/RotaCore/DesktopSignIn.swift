import Foundation

/// How a saved account's Desktop sign-in stands (docs/specs/login-expiry/spec.md).
public enum DesktopSignInState: Equatable, Sendable {
    /// More than 7 days left or no known expiry. Also the signed-in account, whose live sign-in Claude keeps fresh
    /// and rota saves again when switching away.
    case ok
    /// 7 days or fewer left, counted in calendar days on this Mac.
    case expiring(expiresAt: Date, daysLeft: Int)
    /// The claude.ai `sessionKey` cookie has expired.
    case expired(at: Date)
    /// A switch to this account ended with Claude on another account or not confirming it: Claude did not take the
    /// saved sign-in. Treated like `expired` until the sign-in is saved again.
    case rejected(at: Date)

    /// Whether rota may switch to the account.
    public var isUsable: Bool {
        switch self {
        case .ok, .expiring: true
        case .expired, .rejected: false
        }
    }

    public var code: String {
        switch self {
        case .ok: "ok"
        case .expiring: "expiring"
        case .expired: "expired"
        case .rejected: "rejected"
        }
    }

    /// When the sign-in stopped being usable; nil while it is.
    public var unusableSince: Date? {
        switch self {
        case .ok, .expiring: nil
        case .expired(let at), .rejected(let at): at
        }
    }
}

public enum DesktopSignIn {
    /// "곧 만료" starts this many calendar days before the expiry.
    public static let warningDays = 7
    /// Seconds from 1601-01-01 (Chrome's cookie epoch) to 1970-01-01.
    static let chromeEpochOffset: Double = 11_644_473_600

    /// When the saved claude.ai `sessionKey` cookie expires: its `expires_utc`, microseconds since 1601-01-01 UTC.
    /// The latest when there are several; nil when none carries one.
    public static func expiresAt(_ signIn: SignIn) -> Date? {
        signIn.cookies.filter { $0["name"]?.text == "sessionKey" }.compactMap { row -> Date? in
            guard case .integer(let raw)? = row["expires_utc"], let micro = Double(raw), micro > 0 else { return nil }
            return Date(timeIntervalSince1970: micro / 1_000_000 - chromeEpochOffset)
        }.max()
    }

    public static func state(of account: SavedAccount, current: String?, now: Date, calendar: Calendar = .current) -> DesktopSignInState {
        if account.accountId == current { return .ok }
        if let rejected = account.signInRejectedAt { return .rejected(at: Date(timeIntervalSince1970: rejected / 1000)) }
        guard let expires = expiresAt(account.signIn) else { return .ok }
        if expires <= now { return .expired(at: expires) }
        let days = SignInDays.left(from: now, to: expires, calendar: calendar)
        return days <= warningDays ? .expiring(expiresAt: expires, daysLeft: days) : .ok
    }

    /// The accounts rota may switch to: every one whose Desktop sign-in is not expired or rejected.
    public static func usable(_ accounts: [SavedAccount], current: String?, now: Date) -> [SavedAccount] {
        accounts.filter { state(of: $0, current: current, now: now).isUsable }
    }

    /// The command line's mark: "데스크톱 로그인 3일 남음 (12월 26일)", "데스크톱 로그인 만료 (12월 7일)"; nil for `ok`.
    public static func mark(_ state: DesktopSignInState, timeZone: TimeZone = .current) -> String? {
        switch state {
        case .ok: return nil
        case .expiring(let at, let days):
            return days == 0 ? "데스크톱 로그인 오늘 만료 (\(UsageText.day(at, timeZone: timeZone)))"
                : "데스크톱 로그인 \(days)일 남음 (\(UsageText.day(at, timeZone: timeZone)))"
        case .expired(let at), .rejected(let at): return "데스크톱 로그인 만료 (\(UsageText.day(at, timeZone: timeZone)))"
        }
    }

    /// Why a switch to an unusable account is refused, two lines; nil for a usable one.
    public static func refusalMessage(name: String, _ state: DesktopSignInState, timeZone: TimeZone = .current) -> String? {
        let first: String
        switch state {
        case .ok, .expiring: return nil
        case .expired(let at): first = "\(name) 로그인이 \(UsageText.day(at, timeZone: timeZone))에 만료돼 전환하지 않았습니다."
        case .rejected: first = "Claude가 \(name) 로그인을 받지 않아 전환하지 않았습니다."
        }
        return first + "\nrota 설정 창에서 이 계정에 다시 로그인해 주세요."
    }

    /// Whether a failed switch means Claude did not take the target's saved sign-in.
    public static func rejects(_ failure: SwitchFailure?) -> Bool {
        failure == .openedOtherAccount || failure == .accountNotConfirmed
    }
}

/// The expiry notices already sent, per account, so each goes out once per account and expiry even across restarts.
public final class SignInNoticeStore: @unchecked Sendable {
    public let file: URL
    private let lock = NSLock()
    public init(file: URL) { self.file = file }

    public func load() -> [String: Set<String>] {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: file),
              let sent = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return sent.mapValues(Set.init)
    }

    public func save(_ sent: [String: Set<String>]) {
        lock.lock(); defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(sent.mapValues { $0.sorted() }) { try? writePrivate(data, to: file) }
    }
}

public enum SignInNotices {
    /// One kind of news about a sign-in: the same kind for several accounts in one check goes out as one notice.
    enum Kind: Hashable {
        case desktopExpiring, desktopExpired, desktopMissing, cliExpiring, cliExpired, cliAccountExpired, cliMissing

        /// The title for two or more accounts: "CLI 로그인 3개가 곧 만료됩니다".
        func groupTitle(_ count: Int) -> String {
            switch self {
            case .desktopExpiring: "데스크톱 로그인 \(count)개가 곧 만료됩니다"
            case .desktopExpired: "데스크톱 로그인 \(count)개가 만료됐습니다"
            case .desktopMissing: "데스크톱 로그인 \(count)개가 없습니다"
            case .cliExpiring: "CLI 로그인 \(count)개가 곧 만료됩니다"
            case .cliExpired, .cliAccountExpired: "CLI 로그인 \(count)개가 만료됐습니다"
            case .cliMissing: "CLI 로그인 \(count)개가 없습니다"
            }
        }
    }

    /// The notices due now and what has been sent once they go out (docs/specs/sign-in-needed/spec.md). Expiring and
    /// expired go out once per account, part, and end; missing once per account and part, forgotten once a sign-in is
    /// saved. Accounts no longer saved drop out of the record. A rejected sign-in sends nothing here: the failed switch
    /// already told the person. `cli` nil leaves the CLI out; `cliAccount` is the account the CLI is on now; `adding` is
    /// an account being added, which is not told its sign-in is missing.
    public static func due(accounts: [SavedAccount], current: String?, now: Date, sent: [String: Set<String>],
                           cli: CLISignIns? = nil, cliAccount: String? = nil, adding: String? = nil,
                           calendar: Calendar = .current) -> (notices: [Notice], sent: [String: Set<String>]) {
        let names = displayNames(accounts)
        var found: [(kind: Kind, notice: Notice, names: [String])] = []
        var after: [String: Set<String>] = [:]
        func add(_ kind: Kind, _ notice: Notice, _ name: String) {
            if let i = found.firstIndex(where: { $0.kind == kind }) { found[i].names.append(name) } else { found.append((kind, notice, [name])) }
        }
        for account in sortedByName(accounts) {
            let id = account.accountId
            var keys = sent[id] ?? []
            let name = names[id] ?? id
            func once(_ key: String, _ kind: Kind, _ notice: Notice) {
                guard !keys.contains(key) else { return }
                keys.insert(key)
                add(kind, notice, name)
            }
            let desktopSaved = account.signIn.hasTokens && account.signIn.hasSessionKey
            if !desktopSaved && id != current {
                if id != adding { once("desktop-missing", .desktopMissing, Notices.desktopSignInMissing(name)) }
            } else {
                keys.remove("desktop-missing")
                switch DesktopSignIn.state(of: account, current: current, now: now, calendar: calendar) {
                case .expiring(let at, let days):
                    once("expiring:\(Int(at.timeIntervalSince1970))", .desktopExpiring,
                         Notices.signInExpiring(name, daysLeft: days, lastSaved: Date(timeIntervalSince1970: account.savedAt / 1000)))
                case .expired(let at):
                    once("expired:\(Int(at.timeIntervalSince1970))", .desktopExpired, Notices.signInExpired(name))
                case .ok, .rejected: break
                }
            }
            if let cli {
                let state = cli.state(of: id, now: now, calendar: calendar)
                if state != .missing { keys.remove("cli-missing") }
                switch state {
                case .expiring(let at, let days):
                    once("cli-expiring:\(Int(at.timeIntervalSince1970))", .cliExpiring, Notices.cliSignInExpiring(name, daysLeft: days, endsAt: at))
                case .expired(let at):
                    once("cli-expired:\(Int(at.timeIntervalSince1970))", id == cliAccount ? .cliAccountExpired : .cliExpired,
                         Notices.cliSignInExpired(name, cliIsOnIt: id == cliAccount))
                case .missing:
                    if id != adding { once("cli-missing", .cliMissing, Notices.cliSignInMissing(name)) }
                case .ok: break
                }
            }
            if !keys.isEmpty { after[id] = keys }
        }
        let notices = found.map { item in
            item.names.count == 1 ? item.notice
                : Notice(title: item.kind.groupTitle(item.names.count), body: item.names.joined(separator: ", "), opens: .panel)
        }
        return (notices, after)
    }
}
