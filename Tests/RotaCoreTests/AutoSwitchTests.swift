import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b
private let C = ClaudeFixture.c

@Suite("Automatic switch")
struct AutoSwitchTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let rules = AutoSwitchRules()

    private func account(_ id: String, _ n: Double) -> SavedAccount {
        SavedAccount(accountId: id, orgId: ClaudeFixture.org, email: "\(id.prefix(1))@example.com", savedAt: n, addedAt: n,
                     signIn: SignIn(config: [:], cookieSchema: 24, cookies: []))
    }
    private var accounts: [SavedAccount] { [account(A, 1), account(B, 2), account(C, 3)] }

    private func reading(_ session: Double, _ week: Double, ago: TimeInterval = 30) -> UsageReading {
        UsageReading(usage: Usage(session: .init(used: session, resetsAt: nil), week: .init(used: week, resetsAt: nil)),
                     readAt: now.addingTimeInterval(-ago))
    }

    private func on(_ change: (inout KeeperState) -> Void = { _ in }) -> KeeperState {
        var state = KeeperState()
        state.autoSwitch = true
        change(&state)
        return state
    }

    private func decide(_ state: KeeperState, usage: [String: UsageReading], cliSaved: Set<String> = [A, B, C],
                        working: Int = 0, current: String? = A) -> AutoSwitchDecision {
        rules.decide(state: state, now: now, current: current, accounts: accounts, usage: usage, cliSaved: cliSaved,
                     working: working, busy: false)
    }

    // Acceptance 1: off by default; off means no switch even at 100%.
    @Test func itIsOffUntilTurnedOnAndOffMeansNoSwitchAtALimit() {
        #expect(KeeperState().autoSwitch == false)
        #expect(decide(KeeperState(), usage: [A: reading(100, 40), B: reading(30, 10)]) == .off)
    }

    // Acceptance 9: at 5H 100% with another account at 30% and its CLI sign-in saved, it switches to that account.
    @Test func atTheFiveHourLimitItSwitchesToTheAccountWithTheLowestFiveHourUsage() {
        let usage = [A: reading(100, 40), B: reading(30, 10), C: reading(50, 5)]
        #expect(decide(on(), usage: usage) == .switchNow(target: B, reason: .session))
    }

    @Test func theWeeklyLimitCountsButAModelLimitDoesNot() {
        #expect(decide(on(), usage: [A: reading(40, 100), B: reading(30, 10)]) == .switchNow(target: B, reason: .week))
        let fable = UsageReading(usage: Usage(session: .init(used: 40, resetsAt: nil), week: .init(used: 50, resetsAt: nil),
                                              models: [.init(name: "Fable", bucket: .init(used: 100, resetsAt: nil))]), readAt: now)
        #expect(decide(on(), usage: [A: fable, B: reading(30, 10)]) == .belowLimit)
    }

    @Test func aStaleOrMissingReadingOfTheCurrentAccountNeverSwitches() {
        #expect(decide(on(), usage: [A: reading(100, 40, ago: 121), B: reading(30, 10)]) == .usageUnknown)
        #expect(decide(on(), usage: [B: reading(30, 10)]) == .usageUnknown)
    }

    // Acceptance 11: no other account free, or none with a CLI sign-in: no switch, with the reason.
    @Test func withNoAccountFreeOrNoCLISignInItDoesNotSwitchAndSaysWhy() {
        let full = decide(on(), usage: [A: reading(100, 40), B: reading(100, 10), C: reading(20, 100)])
        #expect(full == .noTarget(reason: .session))
        #expect(full.explanation(names: [:])?.contains("CLI 로그인이 없어 전환하지 않습니다") == true)
        #expect(decide(on(), usage: [A: reading(100, 40), B: reading(30, 10)], cliSaved: [A]) == .noTarget(reason: .session))
        // Once one account has room again, the next reading switches.
        #expect(decide(on(), usage: [A: reading(100, 40), B: reading(99, 10), C: reading(20, 100)]) == .switchNow(target: B, reason: .session))
    }

    // Acceptance 12: working sessions hold it back, never for more than 10 minutes.
    @Test func workingSessionsHoldTheSwitchBackForAtMostTenMinutes() {
        let usage = [A: reading(100, 40), B: reading(30, 10)]
        let started = now.addingTimeInterval(-300)
        let waiting = decide(on { $0.waitingSince = started }, usage: usage, working: 2)
        #expect(waiting == .waiting(target: B, reason: .session, since: started, deadline: started.addingTimeInterval(600)))
        #expect(decide(on { $0.waitingSince = now.addingTimeInterval(-600) }, usage: usage, working: 2) == .switchNow(target: B, reason: .session))
        #expect(decide(on { $0.waitingSince = started }, usage: usage, working: 0) == .switchNow(target: B, reason: .session))
    }

    // Acceptance 12: a missed reading or a switch in progress does not start the 10-minute wait over.
    @Test func onlyARealChangeStartsTheWaitOver() {
        #expect(!AutoSwitchDecision.usageUnknown.endsWait)
        #expect(!AutoSwitchDecision.busy.endsWait)
        #expect(AutoSwitchDecision.belowLimit.endsWait)
        #expect(AutoSwitchDecision.noTarget(reason: .session).endsWait)
    }

    // Acceptance 13: 30 minutes without automatic switches after a failed one.
    @Test func itRestsWhilePausedAfterAFailure() {
        let until = now.addingTimeInterval(600)
        #expect(decide(on { $0.pausedUntil = until }, usage: [A: reading(100, 40), B: reading(30, 10)]) == .paused(until: until))
        #expect(decide(on { $0.pausedUntil = now.addingTimeInterval(-1) }, usage: [A: reading(100, 40), B: reading(30, 10)])
                == .switchNow(target: B, reason: .session))
    }

    // Acceptance 14: the previous account's limit resetting is no reason to go back.
    @Test func thePreviousAccountRecoveringIsNoReasonToSwitchBack() {
        let state = on { $0.lastSwitch = AutoSwitchEvent(at: now.addingTimeInterval(-3600), from: A, to: B, reason: .session) }
        #expect(decide(state, usage: [A: reading(0, 10), B: reading(60, 40)], current: B) == .belowLimit)
    }

    @Test func theNextInLineIsTheSamePickAndSkipsAccountsWithoutACLISignIn() {
        let usage = [A: reading(10, 40), B: reading(30, 10), C: reading(5, 5)]
        #expect(NextInLine.pick(from: accounts, current: A, usage: usage, cliSaved: [A, B, C], now: now)?.accountId == C)
        #expect(NextInLine.pick(from: accounts, current: A, usage: usage, cliSaved: [A, B], now: now)?.accountId == B)
        #expect(NextInLine.pick(from: accounts, current: A, usage: [A: reading(10, 40)], cliSaved: [A, B, C], now: now) == nil)
    }

    @Test func theStateIsKeptInAFileTheCommandLineCanRead() throws {
        let f = try KeeperFixture()
        let store = KeeperStore(file: f.app.keeper)
        store.update { $0.autoSwitch = true; $0.lastSwitch = AutoSwitchEvent(at: now, from: A, to: B, reason: .week, carried: 2) }
        let read = KeeperStore(file: f.app.keeper).load()
        #expect(read.autoSwitch)
        #expect(read.lastSwitch?.carried == 2)
        #expect(read.lastSwitch?.reason == .week)
    }

    @Test func recentActivityCountsConversationsWrittenInTheLastTwoMinutes() throws {
        let f = try KeeperFixture()
        let project = f.root.appendingPathComponent("projects/-x")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let fresh = project.appendingPathComponent("a.jsonl"), old = project.appendingPathComponent("b.jsonl")
        try Data().write(to: fresh); try Data().write(to: old)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: old.path)
        #expect(RecentActivity.conversations(projects: f.root.appendingPathComponent("projects")) == 1)
    }
}
