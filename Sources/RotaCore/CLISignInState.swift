import Foundation

/// How a saved account's CLI sign-in stands (docs/specs/sign-in-needed/spec.md).
public enum CLISignInState: Equatable, Sendable {
    /// More than 7 days left, or no known end.
    case ok
    /// 7 days or fewer left, counted in calendar days on this Mac.
    case expiring(expiresAt: Date, daysLeft: Int)
    /// The sign-in's `refreshTokenExpiresAt` has passed: the CLI can no longer get a token with it.
    case expired(at: Date)
    /// No CLI sign-in is saved for the account.
    case missing

    /// Whether a switch may put this sign-in in the CLI.
    public var isUsable: Bool {
        switch self {
        case .ok, .expiring: true
        case .expired, .missing: false
        }
    }

    public var code: String {
        switch self {
        case .ok: "ok"
        case .expiring: "expiring"
        case .expired: "expired"
        case .missing: "missing"
        }
    }

    public var expiresAt: Date? {
        switch self {
        case .expiring(let at, _), .expired(let at): at
        case .ok, .missing: nil
        }
    }
}

/// The saved CLI sign-ins: which accounts have one, and when each ends. Read from rota's own Keychain items, so it
/// asks for nothing; the CLI's live sign-in is saved there whenever rota refreshes, so it counts too.
public struct CLISignIns: Equatable, Sendable {
    public var saved: Set<String>
    /// `claudeAiOauth.refreshTokenExpiresAt` of each saved sign-in that carries one.
    public var expiries: [String: Date]

    public init(saved: Set<String> = [], expiries: [String: Date] = [:]) { self.saved = saved; self.expiries = expiries }

    public func state(of accountId: String, now: Date, calendar: Calendar = .current) -> CLISignInState {
        guard saved.contains(accountId) else { return .missing }
        guard let expires = expiries[accountId] else { return .ok }
        if expires <= now { return .expired(at: expires) }
        let days = SignInDays.left(from: now, to: expires, calendar: calendar)
        return days <= DesktopSignIn.warningDays ? .expiring(expiresAt: expires, daysLeft: days) : .ok
    }

    /// The accounts whose CLI sign-in a switch may put in the CLI.
    public func usable(now: Date) -> Set<String> {
        saved.filter { id in expiries[id].map { $0 > now } ?? true }
    }
}

public enum CLISignIn {
    /// When a saved CLI sign-in (`{"claudeAiOauth": …}`) ends: its `refreshTokenExpiresAt`, milliseconds since 1970.
    public static func expiresAt(_ entry: Data) -> Date? {
        guard let object = try? JSONSerialization.jsonObject(with: entry) as? [String: Any],
              let login = object[CLIAccounts.loginKey] as? [String: Any],
              let raw = login["refreshTokenExpiresAt"] as? NSNumber, raw.doubleValue > 0 else { return nil }
        return Date(timeIntervalSince1970: raw.doubleValue / 1000)
    }

    /// The command line's mark for an account's `rota run` login; nil when it has none.
    public static func runMark(_ state: CLISignInState) -> String? {
        switch state {
        case .missing: nil
        case .ok: "실행용 로그인"
        case .expiring(let at, let days): days == 0 ? "실행용 로그인 오늘 만료" : "실행용 로그인 \(days)일 남음 (\(UsageText.day(at)))"
        case .expired(let at): "실행용 로그인 만료 (\(UsageText.day(at)))"
        }
    }

    /// The command line's mark: "CLI 로그인 5일 남음 (12월 28일)", "CLI 로그인 만료 (12월 21일)", "CLI 로그인 없음"; nil for `ok`.
    public static func mark(_ state: CLISignInState, timeZone: TimeZone = .current) -> String? {
        switch state {
        case .ok: return nil
        case .expiring(let at, let days):
            return days == 0 ? "CLI 로그인 오늘 만료 (\(UsageText.day(at, timeZone: timeZone)))"
                : "CLI 로그인 \(days)일 남음 (\(UsageText.day(at, timeZone: timeZone)))"
        case .expired(let at): return "CLI 로그인 만료 (\(UsageText.day(at, timeZone: timeZone)))"
        case .missing: return "CLI 로그인 없음"
        }
    }
}

/// Days left until an expiry, as calendar days on this Mac: 12월 23일 10:12 to 12월 26일 19:51 is 3.
enum SignInDays {
    static func left(from now: Date, to expires: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expires)).day ?? 0
    }
}
