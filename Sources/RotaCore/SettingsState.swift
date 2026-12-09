import Foundation

/// One saved account in the settings window's Accounts tab.
public struct SettingsAccountRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// Claude Desktop is signed in to this account: the row carries "지금".
    public let isCurrent: Bool
    /// A complete Desktop sign-in is saved.
    public let desktopSaved: Bool
    /// A CLI sign-in is saved; without one the CLI column reads "로그인 필요".
    public let cliSaved: Bool
    /// The Desktop column: ✓, "N일 남음", or a red "만료" that signs in again.
    public var desktop: DesktopCell = .saved
    /// The CLI column: ✓, "N일 남음", a red "만료", or "로그인 필요"; all but ✓ receive the CLI sign-in again.
    public var cli: CLICell = .saved

    public init(id: String, name: String, isCurrent: Bool, desktopSaved: Bool, cliSaved: Bool, desktop: DesktopCell? = nil) {
        self.id = id; self.name = name; self.isCurrent = isCurrent; self.desktopSaved = desktopSaved; self.cliSaved = cliSaved
        self.desktop = desktop ?? (desktopSaved ? .saved : .missing)
        self.cli = cliSaved ? .saved : .missing
    }

    public static func make(accounts: [SavedAccount], current: Identity?, cli: CLISignIns, now: Date = Date(),
                            timeZone: TimeZone = .current) -> [SettingsAccountRow] {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return make(accounts: accounts, current: current, cliSaved: cli.saved, now: now, timeZone: timeZone).map { row in
            var row = row
            row.cli = CLICell.make(cli.state(of: row.id, now: now, calendar: calendar), timeZone: timeZone)
            return row
        }
    }

    /// The Accounts tab's rows, in the panel's name order.
    public static func make(accounts: [SavedAccount], current: Identity?, cliSaved: Set<String>, now: Date = Date(),
                            timeZone: TimeZone = .current) -> [SettingsAccountRow] {
        let names = displayNames(accounts)
        return sortedByName(accounts).map {
            let saved = $0.signIn.hasTokens && $0.signIn.hasSessionKey
            let state = DesktopSignIn.state(of: $0, current: current?.account, now: now)
            return SettingsAccountRow(id: $0.accountId, name: names[$0.accountId] ?? $0.accountId, isCurrent: $0.accountId == current?.account,
                                      desktopSaved: saved, cliSaved: cliSaved.contains($0.accountId),
                                      desktop: saved ? DesktopCell.make(state, lastSaved: Date(timeIntervalSince1970: $0.savedAt / 1000),
                                                                         timeZone: timeZone) : .missing)
        }
    }
}

/// The settings window's Desktop column for one account (docs/specs/login-expiry/spec.md).
public enum DesktopCell: Equatable, Sendable {
    /// No complete Desktop sign-in is saved: "없음".
    case missing
    /// ✓
    case saved
    /// "3일 남음" or "오늘까지", secondary; `help` gives the exact time.
    case expiring(text: String, help: String)
    /// A red "만료" that asks to sign in again.
    case expired(help: String)

    public static func make(_ state: DesktopSignInState, lastSaved: Date, timeZone: TimeZone = .current) -> DesktopCell {
        switch state {
        case .ok: return .saved
        case .expiring(let at, let days):
            return .expiring(text: days == 0 ? "오늘까지" : "\(days)일 남음",
                             help: "\(UsageText.format(at, "M월 d일 HH:mm", timeZone: timeZone))에 만료됩니다. \(UsageText.day(lastSaved, timeZone: timeZone)) 뒤로 쓰지 않았습니다.")
        case .expired(let at):
            return .expired(help: "\(UsageText.day(at, timeZone: timeZone))에 만료됐습니다. 누르면 다시 로그인합니다.")
        case .rejected(let at):
            return .expired(help: "\(UsageText.day(at, timeZone: timeZone))에 Claude가 이 로그인을 받지 않았습니다. 누르면 다시 로그인합니다.")
        }
    }

    public var isExpired: Bool { if case .expired = self { true } else { false } }
}

/// The settings window's CLI column for one account (docs/specs/sign-in-needed/spec.md).
public enum CLICell: Equatable, Sendable {
    /// "로그인 필요"
    case missing
    /// ✓
    case saved
    /// "5일 남음" or "오늘까지", secondary.
    case expiring(text: String, help: String)
    /// A red "만료".
    case expired(help: String)

    public static func make(_ state: CLISignInState, timeZone: TimeZone = .current) -> CLICell {
        switch state {
        case .ok: return .saved
        case .missing: return .missing
        case .expiring(let at, let days):
            return .expiring(text: days == 0 ? "오늘까지" : "\(days)일 남음",
                             help: "\(UsageText.format(at, "M월 d일 HH:mm", timeZone: timeZone))에 만료됩니다. 누르면 브라우저에서 다시 로그인합니다.")
        case .expired(let at):
            return .expired(help: "CLI 로그인이 \(UsageText.day(at, timeZone: timeZone))에 만료됐습니다. 누르면 브라우저에서 다시 로그인합니다.")
        }
    }
}

/// Where receiving one account's CLI sign-in stands (settings window, Accounts tab).
public enum CLISignInStage: Equatable, Sendable {
    /// `claude auth login` is starting.
    case starting
    /// The browser was asked to open; `url` is the sign-in address once Claude Code printed it, for
    /// signing in elsewhere and pasting the code back.
    case waiting(url: URL?)
    /// The code was handed over, or the browser returned; the sign-in is being checked and saved.
    case saving
    case done
    case failed(String)

    public var isActive: Bool {
        switch self {
        case .starting, .waiting, .saving: true
        case .done, .failed: false
        }
    }
}

public struct CLISignInStatus: Equatable, Sendable {
    public let accountId: String
    public let accountName: String
    public let email: String?
    public var stage: CLISignInStage
    public init(accountId: String, accountName: String, email: String?, stage: CLISignInStage) {
        self.accountId = accountId; self.accountName = accountName; self.email = email; self.stage = stage
    }
}
