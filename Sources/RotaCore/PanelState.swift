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
    /// The automatic switch would pick this account next: the "다음" badge.
    public var isNext = false
    /// Why usage is unavailable, shown on hover.
    public var failureReason: String?

    /// A reached 5H or WK limit dims the account.
    public var isAtLimit: Bool { session.atLimit || week.atLimit }
    /// The signed-in account opens to show model limits and limit resets, only when it has either.
    public var isExpandable: Bool { !models.isEmpty || limitResets != nil }
    /// "8% · 34%", for the other accounts.
    public var compactUsage: String { "\(session.percent) · \(week.percent)" }
}

public enum SwitchDecision: Equatable, Sendable {
    case none, confirm(working: Int), start

    /// Clicking an account: the current one does nothing; another asks first when sessions are working.
    public static func onSelect(_ accountId: String, current: Identity?, working: Int) -> SwitchDecision {
        if accountId == current?.account { return .none }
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
                            phase: Phase, now: Date, cli: CLIState? = nil, next: String? = nil) -> PanelState {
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
                isNext: !isCurrent && account.accountId == next,
                failureReason: entry?.failure?.reason)
        }
        return PanelState(rows: rows, busy: busy)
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
                     message: "Claude에서 세션 \(working)개가 2분 안에 일했습니다. 전환하면 Claude가 다시 시작되어 이 세션들이 멈춥니다. 전환한 뒤 다시 이어 할 수 있습니다.",
                     buttons: ["전환", "취소"])
    }

    public static func switchFailed(to name: String, message: String, putBack: String?) -> AlertContent {
        AlertContent(title: "\(name) 계정으로 전환하지 못했습니다", message: message,
                     buttons: putBack.map { ["\($0) 계정으로 되돌리기", "확인"] } ?? ["확인"])
    }

    public static func syncSkipped(to name: String, reason: String) -> AlertContent {
        AlertContent(title: "\(name) 계정으로 전환했습니다",
                     message: "세션을 맞추지 않았습니다. \(reason). 다음 전환 때 맞춥니다.",
                     buttons: ["확인"])
    }

    /// After a switch whose target has no saved CLI sign-in. `cli` names the CLI's account, nil when signed out.
    public static func cliNotFollowing(to name: String, cli: String?) -> AlertContent {
        let state = cli.map { "CLI는 \($0) 계정에 그대로 있습니다." } ?? "CLI는 로그아웃된 그대로입니다."
        return AlertContent(title: "\(name) 계정으로 전환했습니다",
                            message: "\(state) 이 계정의 CLI 로그인이 저장돼 있지 않습니다. 설정 창의 계정 탭에서 CLI 로그인을 받으면 다음 전환부터 CLI도 함께 넘어갑니다.",
                            buttons: ["확인"])
    }

    public static func cliFailed(to name: String, message: String) -> AlertContent {
        AlertContent(title: "\(name) 계정으로 전환했습니다",
                     message: "CLI는 이전 계정에 그대로 있습니다. \(message)", buttons: ["확인"])
    }

    public static func confirmRemove(_ name: String) -> AlertContent {
        AlertContent(title: "\(name) 계정을 뺄까요?",
                     message: "rota에 저장한 이 계정의 데스크톱 로그인 사본과 CLI 로그인 사본만 지웁니다. 지금 Claude 데스크톱과 CLI의 로그인, 세션은 바뀌지 않습니다. 되돌릴 수 없습니다.",
                     buttons: ["빼기", "취소"])
    }

    public static let addAccountReady = AlertContent(
        title: "Claude 데스크톱에서 로그인해 주세요",
        message: "Claude가 이 맥에서만 로그아웃된 채 다시 열렸습니다. 추가할 계정으로 로그인하면 저장되고, 이어서 브라우저에서 CLI 로그인을 받습니다.",
        buttons: ["확인"])

    public static let batonRunning = AlertContent(
        title: "Claude Desktop Baton을 꺼 주세요",
        message: "rota와 Baton이 함께 돌면 서로의 로그인을 덮어씁니다. Baton이 꺼질 때까지 rota는 전환하지 않습니다.",
        buttons: ["확인"])

    public static func offerBatonImport(count: Int) -> AlertContent {
        AlertContent(title: "Baton에서 계정 \(count)개를 가져올까요?",
                     message: "Claude Desktop Baton에 저장된 데스크톱 로그인과 CLI 로그인을 rota로 옮겨 담습니다. Baton의 저장 내용은 그대로 남습니다. macOS가 Baton의 키체인 항목에 접근해도 되는지 물으면 허용해 주세요.",
                     buttons: ["가져오기", "나중에"])
    }

    public static func batonImported(_ report: BatonImportReport) -> AlertContent {
        if report.found == 0 {
            return AlertContent(title: "가져올 계정이 없습니다", message: "Claude Desktop Baton에 저장된 계정을 찾지 못했습니다.", buttons: ["확인"])
        }
        return AlertContent(title: "Baton에서 계정을 가져왔습니다",
                            message: "데스크톱 로그인 \(report.desktop)개와 CLI 로그인 \(report.cli)개를 가져왔습니다. rota에 이미 있는 같거나 더 새로운 사본은 그대로 두었습니다.",
                            buttons: ["확인"])
    }

    public static func commandLineInstalled(onPath: Bool?) -> AlertContent {
        let message: String
        switch onPath {
        case true?:
            message = "새 터미널에서 `rota help`를 실행할 수 있습니다."
        case false?:
            message = "~/.local/bin이 PATH에 없어 터미널이 아직 찾지 못합니다. 셸 설정 파일(예: ~/.zshrc)에 아래 줄을 넣고 새 터미널을 여세요.\n\nexport PATH=\"$HOME/.local/bin:$PATH\""
        case nil:
            message = "~/.local/bin에 설치했습니다. 새 터미널이 `rota`를 찾지 못하면 셸 설정 파일에 아래 줄을 넣으세요.\n\nexport PATH=\"$HOME/.local/bin:$PATH\""
        }
        return AlertContent(title: "명령줄 도구를 설치했습니다", message: message, buttons: ["확인"])
    }

    public static func commandLineFailed(_ message: String) -> AlertContent {
        AlertContent(title: "명령줄 도구를 설치하지 못했습니다", message: message, buttons: ["확인"])
    }
}
