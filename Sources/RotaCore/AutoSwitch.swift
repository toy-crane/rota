import Foundation

/// Which limit made an automatic switch happen. Model limits never do (docs/specs/rota-keeper/spec.md).
public enum LimitReason: String, Codable, Equatable, Sendable {
    case session, week
    /// "5H 한도"
    public var text: String { self == .session ? "5H 한도" : "WK 한도" }
}

public struct AutoSwitchEvent: Codable, Equatable, Sendable {
    public var at: Date
    public var from: String
    public var to: String
    public var reason: LimitReason
    /// Conversations reopened on the new account after it.
    public var carried: Int
    public init(at: Date, from: String, to: String, reason: LimitReason, carried: Int = 0) {
        self.at = at; self.from = from; self.to = to; self.reason = reason; self.carried = carried
    }
}

public struct AutoSwitchFailure: Codable, Equatable, Sendable {
    public var at: Date
    public var from: String
    public var to: String
    public var reason: LimitReason
    public var message: String
    /// Whether rota put the previous account back on its own.
    public var putBack: Bool
    public init(at: Date, from: String, to: String, reason: LimitReason, message: String, putBack: Bool) {
        self.at = at; self.from = from; self.to = to; self.reason = reason; self.message = message; self.putBack = putBack
    }
}

/// This Mac's automatic-switch setting and what it last did. Written by the menu bar app; the command line reads it.
public struct KeeperState: Codable, Equatable, Sendable {
    /// Off until turned on, on each Mac separately.
    public var autoSwitch = false
    public var lastSwitch: AutoSwitchEvent?
    public var lastFailure: AutoSwitchFailure?
    /// No automatic switch until then, after a failed one.
    public var pausedUntil: Date?
    /// Since when an automatic switch has been waiting for sessions to go quiet.
    public var waitingSince: Date?
    /// The failure was seen in the panel; the menu bar dot no longer shows it.
    public var failureSeen = false
    public init() {}
}

public final class KeeperStore: @unchecked Sendable {
    public let file: URL
    private let lock = NSLock()
    public init(file: URL) { self.file = file }

    public func load() -> KeeperState {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    @discardableResult
    public func update(_ change: (inout KeeperState) -> Void) -> KeeperState {
        lock.lock(); defer { lock.unlock() }
        var state = read()
        let before = state
        change(&state)
        if state != before, let data = try? JSONEncoder().encode(state) { try? writePrivate(data, to: file) }
        return state
    }

    private func read() -> KeeperState {
        guard let data = try? Data(contentsOf: file) else { return KeeperState() }
        return (try? JSONDecoder().decode(KeeperState.self, from: data)) ?? KeeperState()
    }
}

/// Usage as the automatic switch reads it: a value and when it was read. A failed read has no value.
public struct UsageReading: Equatable, Sendable {
    public var usage: Usage
    public var readAt: Date
    public init(usage: Usage, readAt: Date) { self.usage = usage; self.readAt = readAt }
}

/// The account the automatic switch would pick next (다음 순번).
public enum NextInLine {
    /// Another account with a saved CLI sign-in, known usage, and neither 5H nor WK at 100%: the lowest 5H, then
    /// the lowest WK, then the account's place in the list.
    public static func pick(from accounts: [SavedAccount], current: String?, usage: [String: UsageReading],
                            cliSaved: Set<String>) -> SavedAccount? {
        accounts.enumerated()
            .filter { $0.element.accountId != current && cliSaved.contains($0.element.accountId) }
            .compactMap { index, account -> (Int, SavedAccount, Usage)? in
                guard let value = usage[account.accountId]?.usage, value.session != nil || value.week != nil,
                      value.session?.isAtLimit != true, value.week?.isAtLimit != true else { return nil }
                return (index, account, value)
            }
            .min { a, b in
                (a.2.session?.used ?? 100, a.2.week?.used ?? 100, a.0) < (b.2.session?.used ?? 100, b.2.week?.used ?? 100, b.0)
            }?.1
    }
}

/// What the automatic switch does now, and why it does not switch.
public enum AutoSwitchDecision: Equatable, Sendable {
    case off
    case busy
    case batonRunning
    case paused(until: Date)
    case currentNotSaved
    /// The signed-in account's usage was not read in the last 2 minutes.
    case usageUnknown
    case belowLimit
    /// At a limit, but no other account can take over.
    case noTarget(reason: LimitReason)
    /// At a limit; waiting for sessions to go quiet, at most until `deadline`.
    case waiting(target: String, reason: LimitReason, since: Date, deadline: Date)
    case switchNow(target: String, reason: LimitReason)

    /// Why no switch happens, for `rota status`; nil when it switches now.
    public func explanation(names: [String: String], timeZone: TimeZone = .current) -> String? {
        switch self {
        case .off: return "자동 전환이 꺼져 있습니다."
        case .busy: return "전환이나 계정 추가가 진행 중입니다."
        case .batonRunning: return "Claude Desktop Baton이 켜져 있어 전환하지 않습니다."
        case .paused(let until): return "자동 전환이 실패해서 \(UsageText.format(until, "HH:mm", timeZone: timeZone))까지 쉽니다."
        case .currentNotSaved: return "Claude 데스크톱이 rota에 저장된 계정에 로그인해 있지 않습니다."
        case .usageUnknown: return "지금 계정의 사용량을 2분 안에 읽지 못해 기다립니다."
        case .belowLimit: return "지금 계정이 5H와 WK 한도에 닿지 않았습니다."
        case .noTarget(let reason):
            return "지금 계정이 \(reason.text)에 닿았지만 다른 계정이 모두 한도에 닿았거나 CLI 로그인이 없어 전환하지 않습니다."
        case .waiting(let target, let reason, _, let deadline):
            return "지금 계정이 \(reason.text)에 닿았습니다. 2분 안에 일한 세션이 있어 \(names[target] ?? target) 계정으로 넘어가기 전에 기다립니다(늦어도 \(UsageText.format(deadline, "HH:mm", timeZone: timeZone)))."
        case .switchNow: return nil
        }
    }

    /// Whether the wait for quiet sessions starts over. A passing reason not to act (a missed usage reading, a switch
    /// in progress, Baton) keeps it, so the 10-minute cap cannot be pushed back.
    public var endsWait: Bool {
        switch self {
        case .off, .paused, .currentNotSaved, .belowLimit, .noTarget: return true
        case .busy, .batonRunning, .usageUnknown, .waiting, .switchNow: return false
        }
    }

    public var code: String {
        switch self {
        case .off: return "off"
        case .busy: return "busy"
        case .batonRunning: return "batonRunning"
        case .paused: return "paused"
        case .currentNotSaved: return "currentNotSaved"
        case .usageUnknown: return "usageUnknown"
        case .belowLimit: return "belowLimit"
        case .noTarget: return "noTarget"
        case .waiting: return "waiting"
        case .switchNow: return "switchNow"
        }
    }
}

public struct AutoSwitchRules: Sendable {
    /// The signed-in account's usage counts only when read this recently.
    public var freshness: TimeInterval = 120
    /// Sessions that worked in this window hold the switch back…
    public var quietWindow: TimeInterval = 120
    /// …but never longer than this.
    public var maxWait: TimeInterval = 600
    /// No automatic switch this long after a failed one.
    public var pauseAfterFailure: TimeInterval = 1800
    public init() {}

    public func decide(state: KeeperState, now: Date, current: String?, accounts: [SavedAccount], usage: [String: UsageReading],
                       cliSaved: Set<String>, working: Int, busy: Bool, batonRunning: Bool) -> AutoSwitchDecision {
        guard state.autoSwitch else { return .off }
        if busy { return .busy }
        if batonRunning { return .batonRunning }
        if let until = state.pausedUntil, now < until { return .paused(until: until) }
        guard let current, accounts.contains(where: { $0.accountId == current }) else { return .currentNotSaved }
        guard let reading = usage[current], (0...freshness).contains(now.timeIntervalSince(reading.readAt)) else { return .usageUnknown }
        let reason: LimitReason
        if reading.usage.session?.isAtLimit == true { reason = .session }
        else if reading.usage.week?.isAtLimit == true { reason = .week }
        else { return .belowLimit }
        guard let target = NextInLine.pick(from: accounts, current: current, usage: usage, cliSaved: cliSaved) else {
            return .noTarget(reason: reason)
        }
        let since = state.waitingSince ?? now
        if working == 0 || now.timeIntervalSince(since) >= maxWait { return .switchNow(target: target.accountId, reason: reason) }
        return .waiting(target: target.accountId, reason: reason, since: since, deadline: since.addingTimeInterval(maxWait))
    }
}

/// Conversations written in the last `window`, by any Claude Code session on this Mac (Remote Control included):
/// the automatic switch waits while there are any.
public enum RecentActivity {
    public static func conversations(projects: URL, now: Date = Date(), window: TimeInterval = 120) -> Int {
        let fm = FileManager.default
        let cutoff = now.addingTimeInterval(-window)
        var count = 0
        for project in (try? fm.contentsOfDirectory(atPath: projects.path)) ?? [] {
            let dir = projects.appendingPathComponent(project)
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".jsonl") {
                if let modified = (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(name).path))?[.modificationDate] as? Date,
                   modified >= cutoff { count += 1 }
            }
        }
        return count
    }
}

/// A name short enough for one panel line: "toycrane1" from "ODD · toycrane1".
public func shortName(_ display: String) -> String {
    display.components(separatedBy: " · ").dropFirst().first ?? display
}
