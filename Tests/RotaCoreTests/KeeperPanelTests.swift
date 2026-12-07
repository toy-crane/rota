import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b
private let C = ClaudeFixture.c

@Suite("Keeper panel")
struct KeeperPanelTests {
    let utc = TimeZone(identifier: "UTC")!
    let names = [A: "ODD · toycrane1", B: "ODD · toycrane2", C: "ODD · toycrane3"]
    /// 2026-12-05 14:30 UTC
    let now = Date(timeIntervalSince1970: 1_796_481_000)

    private func at(_ hour: Int, _ minute: Int) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = utc
        return c.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
    }

    private func panel(_ change: (inout KeeperState) -> Void = { _ in }, decision: AutoSwitchDecision = .belowLimit,
                       next: String? = B, servers: [RCServerView] = []) -> KeeperPanel {
        var state = KeeperState()
        state.autoSwitch = true
        change(&state)
        var calendar = Calendar.current
        calendar.timeZone = utc
        return KeeperPanel.make(state: state, decision: decision, next: next, servers: servers,
                                names: names, now: now, timeZone: utc)
    }

    @Test func anOlderSwitchReadsAsTheLastOne() {
        let p = panel { $0.lastSwitch = AutoSwitchEvent(at: at(12, 20), from: C, to: A, reason: .session) }
        #expect(p.lines == [PanelLine("마지막 12:20 · toycrane3 → toycrane1")])
        #expect(!p.problem)
        #expect(p.next == B)
    }

    @Test func aSwitchThatJustHappenedIsBoldWithTheReasonAndTheReopenedConversations() {
        let p = panel { $0.lastSwitch = AutoSwitchEvent(at: at(14, 20), from: A, to: B, reason: .session, carried: 2) }
        #expect(p.lines == [PanelLine("방금 14:20 · toycrane1 → toycrane2 (5H 한도)", emphasized: true),
                            PanelLine("RC 대화 2개를 이어 붙였습니다.")])
    }

    // Acceptance 13: a failed automatic switch shows what happened, that it was put back, and the pause.
    @Test func aFailedSwitchShowsTheFailureThePutBackAndThePauseAndRaisesTheDotUntilSeen() {
        let failure = AutoSwitchFailure(at: at(14, 20), from: A, to: B, reason: .session, message: "Claude가 계정을 확인하지 않았습니다.", putBack: true)
        let p = panel { $0.lastFailure = failure; $0.pausedUntil = at(14, 50) }
        #expect(p.lines == [PanelLine("자동 전환 실패 14:20 · toycrane1 → toycrane2", emphasized: true),
                            PanelLine("Claude가 계정을 확인하지 않았습니다. toycrane1 계정으로 되돌렸습니다. 14:50까지 쉽니다.")])
        #expect(p.problem)
        #expect(!panel { $0.lastFailure = failure; $0.failureSeen = true }.problem)
    }

    // Acceptance 11: no next in line raises the dot and says why.
    @Test func noAccountNextInLineSaysSoAndRaisesTheDot() {
        let p = panel(next: nil)
        #expect(p.lines.first?.text == "넘어갈 계정이 없습니다. 모두 한도에 닿았거나 CLI 로그인이 없습니다.")
        #expect(p.problem)
        #expect(p.next == nil)
        // With the automatic switch off, nothing of it shows (as in rota-foundation).
        let off = panel({ $0.autoSwitch = false }, next: nil)
        #expect(off.lines.isEmpty && !off.problem && off.next == nil)
    }

    @Test func waitingForQuietSessionsIsShown() {
        let p = panel(decision: .waiting(target: B, reason: .week, since: at(14, 25), deadline: at(14, 35)))
        #expect(p.lines.first == PanelLine("WK 한도에 닿았습니다. 늦어도 14:35에 toycrane2(으)로 넘어갑니다.", emphasized: true))
    }

    // Acceptance 8: a folder waiting for a person is yellow with its hint, and the menu bar gets a dot.
    // 2026-12-07: only folders the person added are listed; one that is off shows its switch and no state.
    @Test func onlyAddedFoldersAreListedWithTheirStateOrOff() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus"), dearly = try f.repo("dearly"), arrowly = try f.repo("arrowly")
        try f.repo("ember")
        let servers = [RCServerView(folder: RCFolder(path: arrowly.path, addedAt: 3, isOn: false), state: .off),
                       RCServerView(folder: RCFolder(path: dearly.path, addedAt: 2), state: .needsTrust),
                       RCServerView(folder: RCFolder(path: nexus.path, addedAt: 1), state: .running)]
        let p = panel(servers: servers)
        #expect(p.folders.map(\.name) == ["arrowly", "dearly", "nexus"])
        #expect(p.folders.map(\.isOn) == [false, true, true])
        #expect(p.folders.map(\.state) == [nil, "확인 필요", "실행 중"])
        #expect(p.folders[1].needsPerson && p.folders[1].hint == "터미널에서 한 번 승인하면 시작됩니다")
        #expect(p.problem)
        #expect(panel(servers: []).folders.isEmpty)
    }

    @Test func theNextAccountCarriesTheBadge() {
        let accounts = [A, B, C].enumerated().map { i, id in
            SavedAccount(accountId: id, orgId: ClaudeFixture.org, email: nil, savedAt: Double(i), signIn: SignIn(config: [:], cookieSchema: 24, cookies: []))
        }
        let state = PanelState.make(accounts: accounts, current: Identity(account: A, org: ClaudeFixture.org), usage: [:],
                                    phase: .idle, now: now, next: B)
        #expect(state.others.map(\.isNext) == [true, false])
    }
}
