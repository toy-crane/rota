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
    /// The saved Desktop sign-in expired, is missing, or Claude did not take it: the row reads "데스크톱 만료" in red and a
    /// click signs it in again instead of switching. The text is shown on hover.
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

/// One part's cell in the panel's "로그인 필요" section (docs/specs/sign-in-needed/spec.md).
public struct SignInCell: Equatable, Sendable {
    public enum Look: Equatable, Sendable {
        /// A dim ✓ that cannot be clicked.
        case ok
        /// "N일" or "오늘", secondary.
        case expiring
        /// A red "만료".
        case expired
        /// An accent "로그인".
        case missing
        /// Being received: a small spinner and "취소".
        case busy
    }
    public let look: Look
    public let text: String
    /// Shown on hover; nil for ✓.
    public let help: String?
    public init(look: Look, text: String, help: String? = nil) { self.look = look; self.text = text; self.help = help }

    public var isClickable: Bool { look != .ok && look != .busy }
    static let ok = SignInCell(look: .ok, text: "✓")
}

/// One account in the panel's "로그인 필요" section.
public struct SignInNeededRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let isCurrent: Bool
    public let desktop: SignInCell
    public let cli: SignInCell
}

public enum SwitchDecision: Equatable, Sendable {
    case none, confirm(working: Int), start
    /// The account's saved Desktop sign-in cannot be used: signing in again is offered instead.
    case signInAgain

    /// Clicking an account: the current one does nothing; one whose sign-in expired is signed in again; another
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
    /// The "로그인 필요" section: accounts whose Desktop or CLI sign-in is not fine, by name; empty hides it.
    public var signInNeeded: [SignInNeededRow] = []

    public init(rows: [AccountRow], busy: Bool, signInNeeded: [SignInNeededRow] = []) {
        self.rows = rows; self.busy = busy; self.signInNeeded = signInNeeded
    }

    /// `cliSignIns` nil leaves the CLI column all ✓; `cliBusy` is the account whose CLI sign-in is being received.
    public static func make(accounts: [SavedAccount], current: Identity?, usage: [String: UsageEntry],
                            phase: Phase, now: Date, cli: CLIState? = nil, cliSignIns: CLISignIns? = nil, cliBusy: String? = nil,
                            timeZone: TimeZone = .current) -> PanelState {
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
                loginExpired: isCurrent ? nil : desktopCell(account, current: current?.account, now: now, timeZone: timeZone)
                    .flatMap { $0.look == .expired || $0.look == .missing ? $0.help : nil })
        }
        let needed = sortedByName(accounts).compactMap { account -> SignInNeededRow? in
            let id = account.accountId
            let desktop = desktopCell(account, current: current?.account, now: now, timeZone: timeZone) ?? .ok
            let cli = id == cliBusy ? SignInCell(look: .busy, text: "")
                : cliSignIns.map { cliCell($0.state(of: id, now: now, calendar: calendar(timeZone)), timeZone: timeZone) } ?? .ok
            guard desktop.look != .ok || cli.look != .ok else { return nil }
            return SignInNeededRow(id: id, name: names[id] ?? id, isCurrent: id == current?.account, desktop: desktop, cli: cli)
        }
        return PanelState(rows: rows, busy: busy, signInNeeded: needed)
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar { var c = Calendar.current; c.timeZone = timeZone; return c }

    /// The Desktop cell; nil while the sign-in is fine. A sign-in Claude did not take reads like an expired one.
    static func desktopCell(_ account: SavedAccount, current: String?, now: Date, timeZone: TimeZone) -> SignInCell? {
        guard account.accountId == current || (account.signIn.hasTokens && account.signIn.hasSessionKey) else {
            return SignInCell(look: .missing, text: "로그인", help: "데스크톱 로그인이 저장돼 있지 않습니다. 누르면 로그인합니다.")
        }
        switch DesktopSignIn.state(of: account, current: current, now: now, calendar: calendar(timeZone)) {
        case .ok: return nil
        case .expiring(let at, let days):
            let lastSaved = Date(timeIntervalSince1970: account.savedAt / 1000)
            return SignInCell(look: .expiring, text: days == 0 ? "오늘" : "\(days)일",
                              help: "\(UsageText.format(at, "M월 d일 HH:mm", timeZone: timeZone))에 만료됩니다. "
                                  + "\(UsageText.day(lastSaved, timeZone: timeZone)) 뒤로 쓰지 않았습니다. 누르면 다시 로그인합니다.")
        case .expired(let at):
            return SignInCell(look: .expired, text: "만료",
                              help: "데스크톱 로그인이 \(UsageText.day(at, timeZone: timeZone))에 만료됐습니다. 누르면 다시 로그인합니다.")
        case .rejected(let at):
            return SignInCell(look: .expired, text: "만료",
                              help: "\(UsageText.day(at, timeZone: timeZone))에 Claude가 이 데스크톱 로그인을 받지 않았습니다. 누르면 다시 로그인합니다.")
        }
    }

    static func cliCell(_ state: CLISignInState, timeZone: TimeZone) -> SignInCell {
        switch state {
        case .ok: return .ok
        case .expiring(let at, let days):
            return SignInCell(look: .expiring, text: days == 0 ? "오늘" : "\(days)일",
                              help: "\(UsageText.format(at, "M월 d일 HH:mm", timeZone: timeZone))에 만료됩니다. 누르면 브라우저에서 다시 로그인합니다.")
        case .expired(let at):
            return SignInCell(look: .expired, text: "만료",
                              help: "CLI 로그인이 \(UsageText.day(at, timeZone: timeZone))에 만료됐습니다. 누르면 브라우저에서 다시 로그인합니다.")
        case .missing:
            return SignInCell(look: .missing, text: "로그인", help: "이 계정의 CLI 로그인을 받지 않았습니다. 누르면 브라우저에서 로그인합니다.")
        }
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

    /// `cliStaysOn`: the account the CLI is on now; a target whose CLI sign-in ended or is missing leaves the CLI there.
    public static func confirmSwitch(to name: String, working: Int, cliStaysOn: String?, cli: CLISignInState) -> AlertContent {
        let plain = confirmSwitch(to: name, working: working)
        let why: String
        switch cli {
        case .expired: why = "만료돼"
        case .missing: why = "없어"
        case .ok, .expiring: return plain
        }
        guard let cliStaysOn else { return plain }
        return AlertContent(title: plain.title, message: plain.message + " CLI 로그인이 \(why) CLI는 \(cliStaysOn)에 남습니다.", buttons: plain.buttons)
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
