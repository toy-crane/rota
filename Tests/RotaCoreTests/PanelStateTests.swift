import Foundation
import Testing
@testable import RotaCore

@Suite("Menu bar panel")
struct PanelStateTests {
    let now = Date(timeIntervalSince1970: 1_793_000_000)   // Monday 2026-10-26 07:33 UTC
    let org = ClaudeFixture.org

    func account(_ id: String, email: String, added: Double) -> SavedAccount {
        SavedAccount(accountId: id, orgId: org, email: email, orgName: "ODD", savedAt: added, addedAt: added,
                     signIn: SignIn(config: [:], cookieSchema: 24, cookies: []))
    }

    // Added in another order than their names, so the name order is what the panel shows.
    var accounts: [SavedAccount] {
        [account(ClaudeFixture.c, email: "toycrane3@example.com", added: 1),
         account(ClaudeFixture.a, email: "toycrane1@example.com", added: 2),
         account(ClaudeFixture.b, email: "toycrane2@example.com", added: 3)]
    }

    var usage: [String: UsageEntry] {
        [ClaudeFixture.a: UsageEntry(usage: Usage(session: .init(used: 42, resetsAt: now.addingTimeInterval(72 * 60)),
                                                  week: .init(used: 18, resetsAt: now.addingTimeInterval(3 * 86_400)))),
         ClaudeFixture.b: UsageEntry(usage: Usage(session: .init(used: 8, resetsAt: nil), week: .init(used: 34, resetsAt: nil))),
         ClaudeFixture.c: UsageEntry(usage: Usage(session: .init(used: 100, resetsAt: now.addingTimeInterval(40 * 60)),
                                                  week: .init(used: 97, resetsAt: nil)))]
    }

    func state(_ phase: Phase = .idle, usage: [String: UsageEntry]? = nil, cli: CLIState? = nil) -> PanelState {
        PanelState.make(accounts: accounts, current: Identity(account: ClaudeFixture.a, org: org),
                        usage: usage ?? self.usage, phase: phase, now: now, cli: cli)
    }

    // AC2: the signed-in account on top, the others below by name, each with its number.
    @Test func theSignedInAccountIsOnTopAndTheOthersFollowByName() throws {
        let panel = state()
        let current = try #require(panel.current)

        #expect(current.name == "ODD · toycrane1" && current.number == 1)
        #expect(panel.others.map(\.name) == ["ODD · toycrane2", "ODD · toycrane3"])
        #expect(panel.others.map(\.number) == [2, 3])
    }

    // Spec: 5H and WK under the signed-in account, each with its reset; a reset days away reads as weekday and time.
    @Test func theSignedInAccountShowsBothLimitsWithTheirResets() throws {
        let current = try #require(state().current)

        #expect(current.session.line("5H") == "5H 42% · 1시간 12분")
        #expect(current.week.line("WK") == "WK 18% · \(UsageText.resetLabel(now.addingTimeInterval(3 * 86_400), from: now))")
        #expect(current.session.fraction == 0.42)
    }

    // Spec: other accounts read "5H% · WK%".
    @Test func otherAccountsReadSessionAndWeekPercent() {
        #expect(state().others.map(\.compactUsage) == ["8% · 34%", "100% · 97%"])
    }

    // AC4: a reached limit dims the account and marks only the reached number; nothing else is marked.
    @Test func onlyAReachedLimitIsMarked() throws {
        let panel = state()
        let reached = try #require(panel.others.last)

        #expect(reached.isAtLimit)
        #expect(reached.session.atLimit && !reached.week.atLimit)
        #expect(!panel.others[0].isAtLimit && panel.current?.isAtLimit == false)
    }

    // A reached limit whose reset has passed is no longer reached; one with no known reset still is.
    @Test func aReachedLimitClearsWhenItsResetPasses() {
        var entries = usage
        entries[ClaudeFixture.c] = UsageEntry(usage: Usage(session: .init(used: 100, resetsAt: now.addingTimeInterval(-60)),
                                                           week: .init(used: 100, resetsAt: nil)))
        let row = state(usage: entries).others.last!

        #expect(!row.session.atLimit && row.week.atLimit)
        #expect(row.session.reset == nil)
    }

    // AC3: the signed-in account expands only when it has a model limit or a usable limit reset.
    @Test func theSignedInAccountExpandsOnlyWithModelLimitsOrLimitResets() throws {
        #expect(state().current?.isExpandable == false)

        let json = Data(#"""
        {"five_hour":{"utilization":42},"seven_day":{"utilization":18,"resets_at":"2026-10-29T12:00:00Z"},
         "limits":[{"kind":"weekly_scoped","percent":24,"resets_at":"2026-10-29T12:00:00Z","scope":{"model":{"display_name":"Fable"}}}],
         "cedar_ember":{"grants":[
           {"label":"Full","resets_left":1,"usable_now":true,"clears":["five_hour","seven_day"],"ends_at":"2026-12-11T00:00:00Z"},
           {"label":"Fable","resets_left":1,"usable_now":true,"clears":["seven_day_overage_included"],"ends_at":"2026-12-20T00:00:00Z"},
           {"label":"Expired","resets_left":2,"usable_now":true,"ends_at":"2026-01-01T00:00:00Z"},
           {"label":"Cooling down","resets_left":3,"usable_now":false}
         ]}}
        """#.utf8)
        var entries = usage
        entries[ClaudeFixture.a] = UsageEntry(usage: try Usage(json: json))
        let current = try #require(state(usage: entries).current)

        #expect(current.isExpandable)
        #expect(current.models.map(\.line) == ["Fable 주간 24% · \(UsageText.resetLabel(Usage.date("2026-10-29T12:00:00Z")!, from: now))"])
        #expect(current.limitResets?.line == "한도 초기화 2회 남음 · \(UsageText.day(Usage.date("2026-12-11T00:00:00Z")!))까지")

        var onlyResets = usage
        onlyResets[ClaudeFixture.a] = UsageEntry(usage: Usage(session: nil, week: nil, limitResets: [
            .init(name: "Full reset", remaining: 1, expiresAt: nil)]))
        #expect(state(usage: onlyResets).current?.limitResets?.line == "한도 초기화 1회 남음")
        #expect(state(usage: onlyResets).current?.isExpandable == true)
    }

    // Spec: the CLI tag appears only on another account the CLI is on.
    @Test func theCLITagMarksAnotherAccountTheCLIIsOn() {
        let onB = state(cli: .account(Identity(account: ClaudeFixture.b, org: org)))
        let onCurrent = state(cli: .account(Identity(account: ClaudeFixture.a, org: org)))
        let signedOut = state(cli: .signedOut)

        #expect(onB.rows.filter(\.isCLI).map(\.id) == [ClaudeFixture.b])
        #expect(onCurrent.rows.allSatisfy { !$0.isCLI })
        #expect(signedOut.rows.allSatisfy { !$0.isCLI })
    }

    // A failed refresh shows dashes, with the reason on hover.
    @Test func aFailedRefreshShowsDashesAndTheReason() {
        var entries = usage
        entries[ClaudeFixture.b] = UsageEntry(usage: entries[ClaudeFixture.b]?.usage, failure: .offline)
        let row = state(usage: entries).others[0]

        #expect(row.compactUsage == "— · —")
        #expect(row.failureReason == UsageFailure.offline.reason)
    }

    @Test func aSwitchDisablesEveryRowAndMarksItsTarget() {
        let panel = state(.switching(accountId: ClaudeFixture.b))

        #expect(panel.busy && panel.rows.allSatisfy(\.isDisabled))
        #expect(panel.rows.filter(\.isTarget).map(\.id) == [ClaudeFixture.b])
        #expect(state(.adding).busy)
    }

    @Test func anUnsavedSignedInAccountLeavesTheTopEmpty() {
        let panel = PanelState.make(accounts: accounts, current: Identity(account: "eeeeeeee-0000-4000-8000-000000000005", org: org),
                                    usage: usage, phase: .idle, now: now)
        #expect(panel.current == nil)
        #expect(panel.others.count == 3)
    }

    // AC6: clicking asks first only when sessions are working; the current account does nothing.
    @Test func clickingAsksFirstOnlyWhenSessionsAreWorking() {
        let current = Identity(account: ClaudeFixture.a, org: org)
        #expect(SwitchDecision.onSelect(ClaudeFixture.a, current: current, working: 3) == .none)
        #expect(SwitchDecision.onSelect(ClaudeFixture.b, current: current, working: 0) == .start)
        #expect(SwitchDecision.onSelect(ClaudeFixture.b, current: current, working: 2) == .confirm(working: 2))
    }

    // AC6 and AC16: the confirmation and the failure alert, in Korean, with a way back.
    @Test func alertsAskBeforeStoppingWorkAndOfferAWayBack() {
        let confirm = Alerts.confirmSwitch(to: "ODD · toycrane2", working: 2)
        #expect(confirm.title == "ODD · toycrane2 계정으로 전환할까요?")
        #expect(confirm.message.contains("세션 2개") && confirm.buttons == ["전환", "취소"])

        let failed = Alerts.switchFailed(to: "ODD · toycrane3", message: "m", putBack: "ODD · toycrane1")
        #expect(failed.buttons == ["ODD · toycrane1 계정으로 되돌리기", "확인"])
        #expect(Alerts.switchFailed(to: "X", message: "m", putBack: nil).buttons == ["확인"])

        let cli = Alerts.cliNotFollowing(to: "ODD · toycrane4", cli: "ODD · toycrane1")
        #expect(cli.message.hasPrefix("CLI는 ODD · toycrane1 계정에 그대로 있습니다."))
        #expect(Alerts.cliNotFollowing(to: "X", cli: nil).message.hasPrefix("CLI는 로그아웃된 그대로입니다."))
    }

    // rota-ui-cleanup 16: the add-account alert only says what to do.
    @Test func addingAnAccountAsksOnlyToSignIn() {
        #expect(Alerts.addAccountReady.message == "추가할 계정으로 로그인해 주세요.")
    }

    // AC15: removing asks first and says only rota's copies go.
    @Test func removingAsksFirst() {
        let alert = Alerts.confirmRemove("ODD · toycrane4")
        #expect(alert.buttons == ["빼기", "취소"])
        #expect(alert.message.contains("로그인을 지웁니다"))
    }

    // AC16: every alert the app can show is in Korean.
    @Test func alertsAreKorean() {
        let all: [AlertContent] = [
            Alerts.confirmSwitch(to: "A", working: 1), Alerts.switchFailed(to: "A", message: "오류", putBack: "B"),
            Alerts.syncSkipped(to: "A", reason: "r"), Alerts.cliNotFollowing(to: "A", cli: nil),
            Alerts.cliFailed(to: "A", message: ""), Alerts.confirmRemove("A"), Alerts.addAccountReady,
            Alerts.batonRunning, Alerts.offerBatonImport(count: 5), Alerts.batonImported(BatonImportReport(desktop: 1, cli: 1, found: 1)),
            Alerts.batonImported(BatonImportReport()), Alerts.commandLineInstalled(onPath: true),
            Alerts.commandLineInstalled(onPath: false), Alerts.commandLineInstalled(onPath: nil), Alerts.commandLineFailed("오류"),
        ]
        for alert in all {
            for text in [alert.title, alert.message] + alert.buttons {
                #expect(text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }, "\(text)")
            }
        }
    }
}
