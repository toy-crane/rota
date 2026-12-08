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
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expires)).day ?? 0
        return days <= warningDays ? .expiring(expiresAt: expires, daysLeft: days) : .ok
    }

    /// The accounts rota may switch to: every one whose Desktop sign-in is not expired or rejected.
    public static func usable(_ accounts: [SavedAccount], current: String?, now: Date) -> [SavedAccount] {
        accounts.filter { state(of: $0, current: current, now: now).isUsable }
    }

    /// The command line's mark: "로그인 3일 남음 (12월 26일)", "로그인 만료 (12월 7일)"; nil for `ok`.
    public static func mark(_ state: DesktopSignInState, timeZone: TimeZone = .current) -> String? {
        switch state {
        case .ok: return nil
        case .expiring(let at, let days):
            return days == 0 ? "로그인 오늘 만료 (\(UsageText.day(at, timeZone: timeZone)))"
                : "로그인 \(days)일 남음 (\(UsageText.day(at, timeZone: timeZone)))"
        case .expired(let at), .rejected(let at): return "로그인 만료 (\(UsageText.day(at, timeZone: timeZone)))"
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
    /// The expiring and expired notices due now, and what has been sent once they go out. Accounts no longer saved
    /// drop out of the record. A rejected sign-in sends nothing here: the failed switch already told the person.
    public static func due(accounts: [SavedAccount], current: String?, now: Date, sent: [String: Set<String>],
                           calendar: Calendar = .current) -> (notices: [Notice], sent: [String: Set<String>]) {
        let names = displayNames(accounts)
        var notices: [Notice] = []
        var after: [String: Set<String>] = [:]
        for account in sortedByName(accounts) {
            let id = account.accountId
            var keys = sent[id] ?? []
            let name = names[id] ?? id
            let key: String?, notice: Notice?
            switch DesktopSignIn.state(of: account, current: current, now: now, calendar: calendar) {
            case .expiring(let at, let days):
                key = "expiring:\(Int(at.timeIntervalSince1970))"
                notice = Notices.signInExpiring(name, daysLeft: days, lastSaved: Date(timeIntervalSince1970: account.savedAt / 1000))
            case .expired(let at):
                key = "expired:\(Int(at.timeIntervalSince1970))"
                notice = Notices.signInExpired(name)
            case .ok, .rejected:
                key = nil; notice = nil
            }
            if let key, let notice, !keys.contains(key) {
                keys.insert(key)
                notices.append(notice)
            }
            if !keys.isEmpty { after[id] = keys }
        }
        return (notices, after)
    }
}
