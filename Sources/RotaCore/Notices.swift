import Foundation

/// Where a click on a notice takes the person.
public enum NoticeTarget: String, Sendable { case panel, accounts }

/// A macOS notification: a title, at most one confirmed fact, and the place a click opens. No buttons
/// (docs/decisions/status-notices.md).
public struct Notice: Equatable, Sendable {
    public let title: String
    public let body: String?
    public let opens: NoticeTarget
    public init(title: String, body: String? = nil, opens: NoticeTarget) { self.title = title; self.body = body; self.opens = opens }
}

/// The notices rota sends: only when the account changed or a person has something to do. Names come in as
/// display names ("ODD · toycrane2") and are shown short, with no particle after them.
public enum Notices {
    public static func autoSwitched(from: String, to: String) -> Notice {
        Notice(title: "자동 전환했습니다", body: "\(shortName(from)) → \(shortName(to))", opens: .panel)
    }

    public static func autoSwitchFailed(_ failure: SwitchFailure?) -> Notice {
        Notice(title: "자동 전환하지 못했습니다", body: failure?.fact, opens: .panel)
    }

    public static func noTarget(allAtLimit: Bool) -> Notice {
        Notice(title: "넘어갈 계정이 없습니다", body: allAtLimit ? "모든 계정이 한도에 도달했습니다." : nil, opens: .panel)
    }

    /// After a switch a person started, to an account with no saved CLI sign-in.
    public static func cliNotFollowing(to name: String) -> Notice {
        Notice(title: "\(shortName(name)) CLI 로그인 필요", opens: .accounts)
    }

    /// After a switch a person started, when moving the CLI failed.
    public static func cliFailed(to name: String) -> Notice {
        Notice(title: "\(shortName(name)) CLI 전환 실패", opens: .accounts)
    }

    /// Every account but the signed-in one was read at its 5H or WK limit: the only case "넘어갈 계정이 없습니다"
    /// gives a reason.
    public static func allAtLimit(accounts: [SavedAccount], current: String?, usage: [String: UsageReading]) -> Bool {
        let others = accounts.filter { $0.accountId != current }
        return !others.isEmpty && others.allSatisfy { account in
            guard let value = usage[account.accountId]?.usage else { return false }
            return value.session?.isAtLimit == true || value.week?.isAtLimit == true
        }
    }

    /// "넘어갈 계정이 없습니다" goes out once when the automatic switch finds no account, and again only after the
    /// signed-in account was below its limit, switched, or the automatic switch was off in between.
    public static func noTargetEpisode(_ decision: AutoSwitchDecision, notified: Bool) -> (send: Bool, notified: Bool) {
        switch decision {
        case .noTarget: return (!notified, true)
        case .off, .belowLimit, .waiting, .switchNow: return (false, false)
        default: return (false, notified)
        }
    }
}
