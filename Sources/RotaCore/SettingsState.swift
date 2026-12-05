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

    public init(id: String, name: String, isCurrent: Bool, desktopSaved: Bool, cliSaved: Bool) {
        self.id = id; self.name = name; self.isCurrent = isCurrent; self.desktopSaved = desktopSaved; self.cliSaved = cliSaved
    }

    /// The Accounts tab's rows, in the panel's name order.
    public static func make(accounts: [SavedAccount], current: Identity?, cliSaved: Set<String>) -> [SettingsAccountRow] {
        let names = displayNames(accounts)
        return sortedByName(accounts).map {
            SettingsAccountRow(id: $0.accountId, name: names[$0.accountId] ?? $0.accountId, isCurrent: $0.accountId == current?.account,
                               desktopSaved: $0.signIn.hasTokens && $0.signIn.hasSessionKey, cliSaved: cliSaved.contains($0.accountId))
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
