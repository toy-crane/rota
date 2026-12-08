import Foundation

/// What the menu bar panel shows, derived from saved accounts, usage, and the switch in progress.
/// Kept free of UI code so the rules can be tested. Switching messages are alerts, not panel content.
public struct UsageEntry: Equatable, Sendable {
    public var usage: Usage?
    public var failure: UsageFailure?
    public var lastAttempt: Date?
    public var checked: Date?
    public init(usage: Usage? = nil, failure: UsageFailure? = nil, lastAttempt: Date? = nil, checked: Date? = nil) {
        self.usage = usage; self.failure = failure; self.lastAttempt = lastAttempt; self.checked = checked
    }
}

public enum Phase: Equatable, Sendable {
    case idle
    case switching(accountId: String)
    case adding
}

/// One limit: its bar, its percent, and when it resets.
public struct Meter: Equatable, Sendable {
    public let fraction: Double
    /// "42%", or "—" when unknown.
    public let percent: String
    /// Reached and not yet reset: the only state drawn in red.
    public let atLimit: Bool
    /// "1시간 12분" or "목 21:00"; nil when unknown or already past.
    public let reset: String?
    public init(fraction: Double, percent: String, atLimit: Bool, reset: String? = nil) {
        self.fraction = fraction; self.percent = percent; self.atLimit = atLimit; self.reset = reset
    }

    static let unknown = Meter(fraction: 0, percent: "—", atLimit: false)

    /// "5H 42% · 1시간 12분"
    public func line(_ label: String) -> String {
        reset.map { "\(label) \(percent) · \($0)" } ?? "\(label) \(percent)"
    }
}

/// A weekly limit for one model, shown when the signed-in account is expanded: "Fable 주간 24% · 목 21:00".
public struct ModelMeter: Equatable, Sendable {
    public let name: String
    public let meter: Meter
    public var line: String { meter.line("\(name) 주간") }
}

/// The limit resets an account can still use, shown when it is expanded.
public struct LimitResetSummary: Equatable, Sendable {
    public let remaining: UInt64
    /// The earliest expiry, "12월 11일"; nil when none expires.
    public let until: String?
    /// "한도 초기화 1회 남음 · 12월 11일까지"
    public var line: String { until.map { "한도 초기화 \(remaining)회 남음 · \($0)까지" } ?? "한도 초기화 \(remaining)회 남음" }
}

public struct AccountRow: Equatable, Sendable, Identifiable {
    public let id: String
    /// The number in the account's circle: its place in the name order, from 1.
    public let number: Int
    public let name: String
    public let isCurrent: Bool
    public let isTarget: Bool
    public let isDisabled: Bool
    public let session: Meter
    public let week: Meter
    public var models: [ModelMeter] = []
    public var limitResets: LimitResetSummary?
    /// The Claude Code CLI is signed in to this account while Claude Desktop is on another.
    public var isCLI = false
    /// Why usage is unavailable, shown on hover.
    public var failureReason: String?
    /// The saved Desktop sign-in expired or Claude did not take it: the row reads "로그인 만료" in red and a click opens
    /// the settings window instead of switching. The text is shown on hover.
    public var loginExpired: String?

    /// A reached 5H or WK limit dims the account.
    public var isAtLimit: Bool { session.atLimit || week.atLimit }
    /// A reached limit or an expired sign-in dims the account's number and name.
    public var isDimmed: Bool { isAtLimit || loginExpired != nil }
    /// The signed-in account opens to show model limits and limit resets, only when it has either.
    public var isExpandable: Bool { !models.isEmpty || limitResets != nil }
    /// "8% · 34%", for the other accounts.
    public var compactUsage: String { "\(session.percent) · \(week.percent)" }
}

public enum SwitchDecision: Equatable, Sendable {
    case none, confirm(working: Int), start
    /// The account's saved sign-in expired: the settings window opens on it instead.
    case signInAgain

    /// Clicking an account: the current one does nothing; one whose sign-in expired opens the settings window; another
    /// asks first when sessions are working.
    public static func onSelect(_ accountId: String, current: Identity?, working: Int,
                                signIn: DesktopSignInState = .ok) -> SwitchDecision {
        if accountId == current?.account { return .none }
        if !signIn.isUsable { return .signInAgain }
        return working > 0 ? .confirm(working: working) : .start
    }
}

public struct PanelState: Equatable, Sendable {
    public let rows: [AccountRow]
    /// The signed-in account, shown apart at the top; nil when it is not saved.
    public var current: AccountRow? { rows.first(where: \.isCurrent) }
    /// Every other saved account, by name.
    public var others: [AccountRow] { rows.filter { !$0.isCurrent } }
    public let busy: Bool

    public static func make(accounts: [SavedAccount], current: Identity?, usage: [String: UsageEntry],
                            phase: Phase, now: Date, cli: CLIState? = nil) -> PanelState {
        let names = displayNames(accounts)
        var target: String?
        let busy: Bool
        switch phase {
        case .idle: busy = false
        case .switching(let id): busy = true; target = id
        case .adding: busy = true
        }

        func meter(_ bucket: Usage.Bucket?, weekly: Bool) -> Meter {
            guard let bucket else { return .unknown }
            let future = bucket.resetsAt.flatMap { $0 > now ? $0 : nil }
            // A limit at 100% counts as reached until it resets; one with no known reset stays reached.
            let reached = bucket.isAtLimit && (bucket.resetsAt == nil || future != nil)
            return Meter(fraction: bucket.used / 100, percent: UsageText.percent(bucket.used), atLimit: reached,
                         reset: future.map { weekly ? UsageText.resetLabel($0, from: now) : UsageText.until($0, from: now) })
        }

        let rows = sortedByName(accounts).enumerated().map { index, account -> AccountRow in
            let entry = usage[account.accountId]
            let shown = entry?.failure == nil ? entry?.usage : nil
            let resets = (shown?.limitResets ?? []).filter { ($0.expiresAt ?? .distantFuture) > now }
            let remaining = resets.reduce(UInt64(0)) { $0 + UInt64($1.remaining) }
            let isCurrent = account.accountId == current?.account
            return AccountRow(
                id: account.accountId, number: index + 1, name: names[account.accountId] ?? account.accountId,
                isCurrent: isCurrent, isTarget: account.accountId == target, isDisabled: busy,
                session: meter(shown?.session, weekly: false), week: meter(shown?.week, weekly: true),
                models: (shown?.models ?? []).map { ModelMeter(name: $0.name, meter: meter($0.bucket, weekly: true)) },
                limitResets: remaining == 0 ? nil : LimitResetSummary(
                    remaining: remaining, until: resets.compactMap(\.expiresAt).min().map { UsageText.day($0) }),
                isCLI: !isCurrent && cli?.identity == account.identity,
                failureReason: entry?.failure?.reason,
                loginExpired: loginExpiredHelp(DesktopSignIn.state(of: account, current: current?.account, now: now)))
        }
        return PanelState(rows: rows, busy: busy)
    }
}

/// The panel's hover text for an account whose saved sign-in can no longer be used; nil while it can.
func loginExpiredHelp(_ state: DesktopSignInState) -> String? {
    switch state {
    case .ok, .expiring: return nil
    case .expired(let at): return "로그인이 \(UsageText.day(at))에 만료됐습니다. 누르면 설정 창에서 다시 로그인할 수 있습니다."
    case .rejected(let at): return "\(UsageText.day(at))에 Claude가 이 로그인을 받지 않았습니다. 누르면 설정 창에서 다시 로그인할 수 있습니다."
    }
}

/// The text of an alert: the first button is the default.
public struct AlertContent: Equatable, Sendable {
    public let title: String
    public let message: String
    public let buttons: [String]
    public init(title: String, message: String, buttons: [String]) {
        self.title = title; self.message = message; self.buttons = buttons
    }
}

public enum Alerts {
    public static func confirmSwitch(to name: String, working: Int) -> AlertContent {
        AlertContent(title: "\(name) 계정으로 전환할까요?",
                     message: "Claude가 다시 시작되어 작업 중인 세션 \(working)개가 멈춥니다.",
                     buttons: ["전환", "취소"])
    }

    /// A switch a person started failed: the one fact rota confirmed, and "되돌리기" when Claude's sign-in changed.
    public static func switchFailed(to name: String, fact: String?, canPutBack: Bool) -> AlertContent {
        AlertContent(title: "\(name) 계정으로 전환하지 못했습니다", message: fact ?? "",
                     buttons: canPutBack ? ["되돌리기", "확인"] : ["확인"])
    }

    public static func confirmRemove(_ name: String) -> AlertContent {
        AlertContent(title: "\(name) 계정을 뺄까요?",
                     message: "rota에 저장한 이 계정의 로그인을 지웁니다. 되돌릴 수 없습니다.",
                     buttons: ["빼기", "취소"])
    }

    public static let addAccountReady = AlertContent(
        title: "Claude 데스크톱에서 로그인해 주세요",
        message: "추가할 계정으로 로그인해 주세요.",
        buttons: ["확인"])

    /// The settings window's "만료": signing in again restarts Claude signed out, as adding an account does.
    public static func confirmSignInAgain(_ name: String, working: Int) -> AlertContent {
        AlertContent(title: "\(name) 계정에 다시 로그인할까요?",
                     message: working > 0 ? "Claude가 로그아웃한 채로 다시 시작되어 작업 중인 세션 \(working)개가 멈춥니다."
                                          : "Claude가 로그아웃한 채로 다시 시작됩니다.",
                     buttons: ["다시 로그인", "취소"])
    }

    /// The add flow's prompt when it signs one account in again.
    public static func signInAgainReady(_ name: String) -> AlertContent {
        AlertContent(title: "Claude 데스크톱에서 로그인해 주세요", message: "\(name) 계정으로 로그인해 주세요.", buttons: ["확인"])
    }

    public static func commandLineInstalled(onPath: Bool?) -> AlertContent {
        let message: String
        switch onPath {
        case true?:
            message = "새 터미널에서 `rota help`를 실행할 수 있습니다."
        case false?:
            message = "~/.local/bin이 PATH에 없습니다. 셸 설정 파일(예: ~/.zshrc)에 아래 줄을 넣고 새 터미널을 여세요.\n\nexport PATH=\"$HOME/.local/bin:$PATH\""
        case nil:
            message = "새 터미널이 `rota`를 찾지 못하면 셸 설정 파일(예: ~/.zshrc)에 아래 줄을 넣으세요.\n\nexport PATH=\"$HOME/.local/bin:$PATH\""
        }
        return AlertContent(title: "명령줄 도구를 설치했습니다",
                            message: message + "\n\nClaude Code가 이 명령을 쓰는 법은 ~/.claude/skills/rota 스킬에 있습니다.", buttons: ["확인"])
    }

    public static func commandLineFailed(_ message: String) -> AlertContent {
        AlertContent(title: "명령줄 도구를 설치하지 못했습니다", message: message, buttons: ["확인"])
    }
}
