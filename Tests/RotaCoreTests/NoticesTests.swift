import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b
private let C = ClaudeFixture.c

/// rota-ui-cleanup: the four macOS notifications, as docs/specs/rota-ui-cleanup/spec.md lists them.
@Suite("Notices")
struct NoticesTests {
    @Test func anAutomaticSwitchSaysWhoItWentFromAndTo() {
        #expect(Notices.autoSwitched(from: "ODD · toycrane1", to: "ODD · toycrane2")
                == Notice(title: "자동 전환했습니다", body: "toycrane1 → toycrane2", opens: .panel))
    }

    @Test func aFailedAutomaticSwitchGivesOnlyTheConfirmedFact() {
        #expect(Notices.autoSwitchFailed(.claudeDidNotQuit)
                == Notice(title: "자동 전환하지 못했습니다", body: "Claude 데스크톱을 종료하지 못했습니다.", opens: .panel))
        #expect(Notices.autoSwitchFailed(nil) == Notice(title: "자동 전환하지 못했습니다", opens: .panel))
    }

    @Test func noAccountToSwitchToSaysAllAreAtTheLimitOnlyWhenTheyAre() {
        #expect(Notices.noTarget(allAtLimit: true)
                == Notice(title: "넘어갈 계정이 없습니다", body: "모든 계정이 한도에 도달했습니다.", opens: .panel))
        #expect(Notices.noTarget(allAtLimit: false) == Notice(title: "넘어갈 계정이 없습니다", opens: .panel))
    }

    @Test func aCLIThatDidNotFollowNamesTheAccountAndOpensTheAccountsTab() {
        #expect(Notices.cliNotFollowing(to: "ODD · toycrane2") == Notice(title: "toycrane2 CLI 로그인 필요", opens: .accounts))
        #expect(Notices.cliFailed(to: "ODD · toycrane2") == Notice(title: "toycrane2 CLI 전환 실패", opens: .accounts))
    }

    @Test func noticesNeverSayRCOrReached() {
        let all = [Notices.autoSwitched(from: "A", to: "B"), Notices.noTarget(allAtLimit: true), Notices.cliNotFollowing(to: "A"),
                   Notices.cliFailed(to: "A")] + [SwitchFailure.claudeDidNotQuit, .claudeDidNotReopen, .openedOtherAccount,
                                                  .accountNotConfirmed].map(Notices.autoSwitchFailed)
        for notice in all {
            for text in [notice.title, notice.body ?? ""] {
                #expect(!text.contains("RC") && !text.contains("닿"), "\(text)")
            }
        }
    }

    private func account(_ id: String) -> SavedAccount {
        SavedAccount(accountId: id, orgId: ClaudeFixture.org, email: nil, savedAt: 0, signIn: SignIn(config: [:], cookieSchema: 24, cookies: []))
    }

    private func reading(session: Double, week: Double) -> UsageReading {
        UsageReading(usage: Usage(session: .init(used: session, resetsAt: nil), week: .init(used: week, resetsAt: nil)), readAt: Date())
    }

    @Test func allAccountsAreAtTheLimitOnlyWhenEveryOtherOneReadsSo() {
        let accounts = [account(A), account(B), account(C)]
        let full = [A: reading(session: 100, week: 40), B: reading(session: 30, week: 100), C: reading(session: 100, week: 100)]
        #expect(Notices.allAtLimit(accounts: accounts, current: A, usage: full))
        var oneFree = full
        oneFree[C] = reading(session: 20, week: 20)
        #expect(!Notices.allAtLimit(accounts: accounts, current: A, usage: oneFree))
        var unknown = full
        unknown[B] = nil
        #expect(!Notices.allAtLimit(accounts: accounts, current: A, usage: unknown))
        #expect(!Notices.allAtLimit(accounts: [account(A)], current: A, usage: full))
    }

    @Test func noAccountToSwitchToIsSentOncePerStretch() {
        var step = Notices.noTargetEpisode(.noTarget(reason: .session), notified: false)
        #expect(step == (true, true))
        step = Notices.noTargetEpisode(.noTarget(reason: .session), notified: step.notified)
        #expect(step == (false, true))
        // A refresh that fails, or a pause, does not end the stretch.
        step = Notices.noTargetEpisode(.usageUnknown, notified: step.notified)
        #expect(step == (false, true))
        step = Notices.noTargetEpisode(.noTarget(reason: .session), notified: step.notified)
        #expect(step == (false, true))
        // Back below the limit, the next stretch is told again.
        step = Notices.noTargetEpisode(.belowLimit, notified: step.notified)
        #expect(step == (false, false))
        #expect(Notices.noTargetEpisode(.noTarget(reason: .week), notified: step.notified) == (true, true))
    }
}
