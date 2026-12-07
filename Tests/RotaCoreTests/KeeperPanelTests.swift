import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b

@Suite("Keeper panel")
struct KeeperPanelTests {
    let utc = TimeZone(identifier: "UTC")!
    /// 2026-12-05 14:30 UTC
    let now = Date(timeIntervalSince1970: 1_796_481_000)

    private func at(_ hour: Int, _ minute: Int) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = utc
        return c.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
    }

    private func panel(_ change: (inout KeeperState) -> Void = { _ in }, servers: [RCServerView] = []) -> KeeperPanel {
        var state = KeeperState()
        state.autoSwitch = true
        change(&state)
        return KeeperPanel.make(state: state, servers: servers, timeZone: utc)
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
        #expect(p.folders.map(\.state) == [nil, "폴더 신뢰 필요", "실행 중"])
        #expect(p.folders[1].needsPerson && p.folders[1].hint == "터미널에서 이 폴더로 claude를 한 번 열고 신뢰를 허용해 주세요.")
        #expect(p.problem)
        #expect(panel(servers: []).folders.isEmpty)
    }

    // rota-ui-cleanup: switch news goes to macOS notifications, so the dot is only for folders waiting for a person.
    @Test func theDotRisesOnlyForAFolderWaitingForAPerson() {
        let failure = AutoSwitchFailure(at: at(14, 20), from: A, to: B, reason: .session, message: "m", putBack: true)
        let failed = panel { $0.lastFailure = failure; $0.pausedUntil = at(14, 50) }
        #expect(!failed.problem)
        let folder = RCFolder(path: "/Users/me/projects/dearly", addedAt: 1)
        for state in [RCServerState.needsTrust, .needsRemoteControl, .needsLogin] {
            #expect(panel(servers: [RCServerView(folder: folder, state: state)]).problem)
        }
        #expect(!panel(servers: [RCServerView(folder: folder, state: .running)]).problem)
    }

    // rota-ui-cleanup: the state names what the person must do; how to do it is on hover.
    @Test func aFolderWaitingForAPersonSaysWhatItNeeds() {
        let folder = RCFolder(path: "/Users/me/projects/dearly", addedAt: 1)
        let trust = panel(servers: [RCServerView(folder: folder, state: .needsTrust)]).folders[0]
        #expect(trust.state == "폴더 신뢰 필요")
        #expect(trust.hint == "터미널에서 이 폴더로 claude를 한 번 열고 신뢰를 허용해 주세요.")
        let remote = panel(servers: [RCServerView(folder: folder, state: .needsRemoteControl)]).folders[0]
        #expect(remote.state == "Remote Control 허용 필요")
        #expect(remote.hint == "터미널에서 claude remote-control을 한 번 실행해 허용해 주세요.")
        // `rota rc list` keeps its own words (the spec leaves command-line output alone).
        #expect(RCServerState.needsTrust.text() == "확인 필요")
        #expect(RCServerState.needsTrust.hint == "터미널에서 한 번 승인하면 시작됩니다")
    }

    // rota-ui-cleanup: the screens say "도달", never "닿".
    @Test func theAutoSwitchHelpSaysReached() {
        #expect(AutoSwitchCopy.description == "5H나 WK 한도에 도달하면 여유가 가장 많은 계정으로 넘어갑니다.")
    }
}
