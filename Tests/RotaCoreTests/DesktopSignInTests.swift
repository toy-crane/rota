import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b
private let C = ClaudeFixture.c

/// docs/specs/login-expiry/spec.md: the saved Desktop sign-in's expiry, the notices, and the switches it refuses.
@Suite("Desktop sign-in expiry")
struct DesktopSignInTests {
    static let seoul = TimeZone(identifier: "Asia/Seoul")!
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = Self.seoul; return c }

    /// 2026-12-23 10:12 in Seoul, the prototype's "today".
    let now = DesktopSignInTests.date(2026, 12, 23, 10, 12)

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = seoul
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// Chrome's `expires_utc`: microseconds since 1601-01-01 UTC.
    static func chrome(_ date: Date) -> CookieValue {
        .integer(String(Int64((date.timeIntervalSince1970 + 11_644_473_600) * 1_000_000)))
    }

    func account(_ id: String, email: String, expires: Date?, savedAt: Date = DesktopSignInTests.date(2026, 11, 30, 12, 38),
                 rejectedAt: Date? = nil) -> SavedAccount {
        var cookie: CookieRow = ["name": .text("sessionKey"), "host_key": .text(".claude.ai")]
        cookie["expires_utc"] = expires.map(Self.chrome) ?? .integer("0")
        return SavedAccount(accountId: id, orgId: ClaudeFixture.org, email: email, orgName: "ODD",
                            savedAt: savedAt.timeIntervalSince1970 * 1000, addedAt: 1,
                            signIn: SignIn(config: ["oauth:tokenCacheV2": "x"], cookieSchema: 24, cookies: [cookie]),
                            signInRejectedAt: rejectedAt.map { $0.timeIntervalSince1970 * 1000 })
    }

    // MARK: reading the expiry

    @Test func theExpiryIsTheSessionKeyCookiesChromeTimestamp() {
        // toycrane4's saved cookie on the owner's Mac: 13441091900869437 µs since 1601 is 2026-12-07 04:38:20 UTC.
        let signIn = SignIn(config: [:], cookieSchema: 24, cookies: [
            ["name": .text("other"), "expires_utc": .integer("13999999999999999")],
            ["name": .text("sessionKey"), "expires_utc": .integer("13441091900869437")],
        ])
        let expected = ISO8601DateFormatter().date(from: "2026-12-07T04:38:20Z")!
        #expect(abs(DesktopSignIn.expiresAt(signIn)!.timeIntervalSince(expected)) < 1)
        #expect(DesktopSignIn.expiresAt(SignIn(config: [:], cookieSchema: 24, cookies: [["name": .text("sessionKey")]])) == nil)
    }

    @Test func statesFollowTheCalendarDaysLeft() {
        func state(_ expires: Date?, current: String? = nil, rejected: Date? = nil) -> DesktopSignInState {
            DesktopSignIn.state(of: account(B, email: "b@x", expires: expires, rejectedAt: rejected), current: current, now: now,
                                calendar: calendar)
        }
        let soon = Self.date(2026, 12, 26, 19, 51)
        #expect(state(soon) == .expiring(expiresAt: soon, daysLeft: 3))
        #expect(state(Self.date(2026, 12, 30, 23, 0)) == .expiring(expiresAt: Self.date(2026, 12, 30, 23, 0), daysLeft: 7))
        #expect(state(Self.date(2026, 12, 31, 1, 0)) == .ok)
        #expect(state(Self.date(2026, 12, 23, 20, 0)) == .expiring(expiresAt: Self.date(2026, 12, 23, 20, 0), daysLeft: 0))
        #expect(state(Self.date(2026, 12, 7, 13, 38)) == .expired(at: Self.date(2026, 12, 7, 13, 38)))
        #expect(state(nil) == .ok)
        // Claude not taking the sign-in counts even with time left on the cookie.
        #expect(state(Self.date(2027, 1, 20), rejected: Self.date(2026, 12, 22)) == .rejected(at: Self.date(2026, 12, 22)))
        // The signed-in account's live sign-in is what Claude uses; its saved copy does not count.
        #expect(state(Self.date(2026, 12, 7), current: B) == .ok)
        #expect(state(Self.date(2026, 12, 7)).isUsable == false)
        #expect(state(soon).isUsable)
    }

    // MARK: notices

    @Test func expiringAndExpiredNoticesGoOutOncePerAccountAndExpiry() {
        let accounts = [account(A, email: "toycrane2@x", expires: Self.date(2027, 1, 20)),
                        account(B, email: "toycrane@x", expires: Self.date(2026, 12, 26, 19, 51)),
                        account(C, email: "toycrane4@x", expires: Self.date(2026, 12, 7, 13, 38))]

        let first = SignInNotices.due(accounts: accounts, current: A, now: now, sent: [:], calendar: calendar)
        #expect(first.notices == [
            Notice(title: "ODD · toycrane 데스크톱 로그인이 3일 뒤 만료됩니다", body: "11월 30일 뒤로 이 계정을 쓰지 않았습니다.", opens: .panel),
            Notice(title: "ODD · toycrane4 데스크톱 로그인이 만료됐습니다", body: "다시 로그인하기 전까지 이 계정으로 전환하지 않습니다.", opens: .panel),
        ])
        #expect(SignInNotices.due(accounts: accounts, current: A, now: now, sent: first.sent, calendar: calendar).notices.isEmpty)

        // Three days on, toycrane has expired: a new condition, one more notice.
        let later = Self.date(2026, 12, 27)
        let second = SignInNotices.due(accounts: accounts, current: A, now: later, sent: first.sent, calendar: calendar)
        #expect(second.notices.map(\.title) == ["ODD · toycrane 데스크톱 로그인이 만료됐습니다"])

        // Signed in again: a new expiry counts afresh; a removed account leaves the record.
        let renewed = [accounts[0], account(B, email: "toycrane@x", expires: Self.date(2027, 1, 2))]
        let third = SignInNotices.due(accounts: renewed, current: A, now: Self.date(2026, 12, 28), sent: second.sent, calendar: calendar)
        #expect(third.notices.map(\.title) == ["ODD · toycrane 데스크톱 로그인이 5일 뒤 만료됩니다"])
        #expect(third.sent[C] == nil)
    }

    @Test func aRejectedSignInSendsNoExpiryNotice() {
        let rejected = account(B, email: "toycrane4@x", expires: Self.date(2026, 12, 7), rejectedAt: Self.date(2026, 12, 8))
        #expect(SignInNotices.due(accounts: [rejected], current: A, now: now, sent: [:], calendar: calendar).notices.isEmpty)
    }

    @Test func noticeCopyFollowsThePrototype() {
        #expect(Notices.signInExpiring("ODD · toycrane", daysLeft: 0, lastSaved: Self.date(2026, 11, 30), timeZone: Self.seoul).title
                == "ODD · toycrane 데스크톱 로그인이 오늘 만료됩니다")
        #expect(Notices.autoSwitchRejected("ODD · toycrane4") == Notice(
            title: "자동 전환하지 못했습니다",
            body: "Claude가 ODD · toycrane4 로그인을 받지 않았습니다. 다시 로그인하기 전까지 이 계정으로 전환하지 않습니다.",
            opens: .accounts))
        #expect(DesktopSignIn.rejects(.openedOtherAccount) && DesktopSignIn.rejects(.accountNotConfirmed))
        #expect(!DesktopSignIn.rejects(.claudeDidNotQuit) && !DesktopSignIn.rejects(nil))
    }

    @Test func noticeStoreKeepsWhatWasSentAcrossLaunches() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rota-notices-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        SignInNoticeStore(file: file).save([B: ["expired:1"]])
        #expect(SignInNoticeStore(file: file).load() == [B: ["expired:1"]])
    }

    // MARK: refusing the switch

    @Test func anExpiredAccountIsRefusedEvenWithForce() {
        let forced = ControlRequest(accountId: B, force: true)
        let expired = DesktopSignInState.expired(at: now)
        #expect(SwitchGate.refusal(for: forced, busy: false, current: A, working: 2, isSaved: true, signIn: expired) == .loginExpired)
        #expect(SwitchGate.refusal(for: forced, busy: false, current: A, working: 2, isSaved: true,
                                   signIn: .rejected(at: now)) == .loginExpired)
        #expect(SwitchGate.refusal(for: forced, busy: true, current: A, working: 0, isSaved: true, signIn: expired) == .switching)
        #expect(SwitchGate.refusal(for: forced, busy: false, current: A, working: 2, isSaved: true,
                                   signIn: .expiring(expiresAt: now, daysLeft: 1)) == nil)
    }

    @Test func theRefusalNamesTheAccountAndTheDay() {
        #expect(DesktopSignIn.refusalMessage(name: "ODD · toycrane4", .expired(at: Self.date(2026, 12, 7, 13, 38)), timeZone: Self.seoul)
                == "ODD · toycrane4 로그인이 12월 7일에 만료돼 전환하지 않았습니다.\nrota 설정 창에서 이 계정에 다시 로그인해 주세요.")
        #expect(DesktopSignIn.refusalMessage(name: "ODD · toycrane4", .rejected(at: now))?.hasPrefix(
            "Claude가 ODD · toycrane4 로그인을 받지 않아 전환하지 않았습니다.") == true)
        #expect(DesktopSignIn.refusalMessage(name: "x", .ok) == nil)
    }

    @Test func theAutomaticSwitchSkipsAnExpiredAccount() {
        let accounts = [account(A, email: "a@x", expires: nil), account(B, email: "b@x", expires: Self.date(2026, 12, 7)),
                        account(C, email: "c@x", expires: Self.date(2027, 1, 20))]
        func reading(_ session: Double) -> UsageReading {
            UsageReading(usage: Usage(session: .init(used: session, resetsAt: nil), week: .init(used: 10, resetsAt: nil)), readAt: now)
        }
        var state = KeeperState()
        state.autoSwitch = true
        let decision = AutoSwitchRules().decide(state: state, now: now, current: A, accounts: accounts,
                                                usage: [A: reading(100), B: reading(1), C: reading(40)], cliSaved: [A, B, C],
                                                working: 0, busy: false)
        #expect(decision == .switchNow(target: C, reason: .session))
        #expect(NextInLine.pick(from: Array(accounts.prefix(2)), current: A, usage: [B: reading(1)], cliSaved: [B], now: now) == nil)
    }

    // MARK: screens

    @Test func thePanelShowsAnExpiredAccountAndOpensTheSettingsWindowForIt() {
        let accounts = [account(A, email: "toycrane2@x", expires: nil), account(B, email: "toycrane@x", expires: Self.date(2026, 12, 26)),
                        account(C, email: "toycrane4@x", expires: Self.date(2026, 12, 7, 13, 38))]
        let panel = PanelState.make(accounts: accounts, current: Identity(account: A, org: ClaudeFixture.org), usage: [:], phase: .idle, now: now)
        let expired = panel.rows.first { $0.id == C }!
        let expiring = panel.rows.first { $0.id == B }!
        #expect(expired.loginExpired?.hasPrefix("로그인이 12월 7일에 만료됐습니다.") == true)
        #expect(expired.isDimmed)
        #expect(expiring.loginExpired == nil && !expiring.isDimmed)

        #expect(SwitchDecision.onSelect(C, current: Identity(account: A, org: ClaudeFixture.org), working: 2,
                                        signIn: .expired(at: now)) == .signInAgain)
        #expect(SwitchDecision.onSelect(A, current: Identity(account: A, org: ClaudeFixture.org), working: 0,
                                        signIn: .expired(at: now)) == .none)
    }

    @Test func theSettingsDesktopColumnShowsDaysLeftOrExpired() {
        let accounts = [account(A, email: "toycrane2@x", expires: Self.date(2026, 12, 7)),
                        account(B, email: "toycrane@x", expires: Self.date(2026, 12, 26, 19, 51)),
                        account(C, email: "toycrane4@x", expires: Self.date(2026, 12, 7, 13, 38))]
        let rows = SettingsAccountRow.make(accounts: accounts, current: Identity(account: A, org: ClaudeFixture.org), cliSaved: [],
                                           now: now, timeZone: Self.seoul)
        let cells = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.desktop) })
        #expect(cells[A] == .saved)
        #expect(cells[B] == .expiring(text: "3일 남음", help: "12월 26일 19:51에 만료됩니다. 11월 30일 뒤로 쓰지 않았습니다."))
        #expect(cells[C] == .expired(help: "12월 7일에 만료됐습니다. 누르면 다시 로그인합니다."))
    }

    @Test func signingInAgainAsksFirst() {
        #expect(Alerts.confirmSignInAgain("ODD · toycrane4", working: 2) == AlertContent(
            title: "ODD · toycrane4 계정에 다시 로그인할까요?",
            message: "Claude가 로그아웃한 채로 다시 시작되어 작업 중인 세션 2개가 멈춥니다.", buttons: ["다시 로그인", "취소"]))
        #expect(Alerts.confirmSignInAgain("ODD · toycrane4", working: 0).message == "Claude가 로그아웃한 채로 다시 시작됩니다.")
        #expect(Alerts.signInAgainReady("ODD · toycrane4").message == "ODD · toycrane4 계정으로 로그인해 주세요.")
    }
}

/// Switches against the Claude stand-in: Claude not taking the saved sign-in marks the account, and saving the sign-in
/// again clears it.
@Suite("Desktop sign-in rejected by Claude", .serialized)
struct RejectedSignInTests {
    @Test func aSwitchClaudeDidNotTakeMarksTheTargetUntilItsSignInIsSavedAgain() async throws {
        let f = try ClaudeFixture(signedIn: B)
        let b = try f.saveSignedIn()
        try f.signIn(A, token: "tok-A")
        try f.saveSignedIn()
        f.fake.loadsInstead = A

        let result = await f.switcher.switchTo(b)

        #expect(result.failure == .openedOtherAccount)
        let marked = try #require(f.store.load(B))
        #expect(marked.signInRejectedAt != nil)
        #expect(DesktopSignIn.state(of: marked, current: A, now: Date()).isUsable == false)

        // Names filled in later keep the mark; signing in again (the add flow's save) clears it.
        var named = marked
        named.email = "b@example.com"
        try f.store.save(named)
        #expect(f.store.load(B)?.signInRejectedAt != nil)
        f.fake.loadsInstead = nil
        try f.signIn(B, token: "tok-B2")
        #expect(f.switcher.saveCurrent()?.signInRejectedAt == nil)
        #expect(f.store.load(B)?.email == "b@example.com")
    }

    @Test func aSwitchThatFailsForAnotherReasonLeavesTheTargetAlone() async throws {
        let f = try ClaudeFixture(signedIn: B)
        let b = try f.saveSignedIn()
        try f.signIn(A, token: "tok-A")
        try f.saveSignedIn()
        f.fake.refusesToQuit = true

        let result = await f.switcher.switchTo(b)

        #expect(result.failure == .claudeDidNotQuit)
        #expect(f.store.load(B)?.signInRejectedAt == nil)
    }
}

/// `rota switch`, `rota accounts` and `rota status` with an expired account (docs/specs/login-expiry/spec.md).
@Suite("Desktop sign-in expiry on the command line", .serialized)
struct DesktopSignInCommandTests {
    final class Requests: @unchecked Sendable { var sent: [ControlRequest] = []; var answer = ControlResponse.done(error: nil) }

    /// A signed in; B saved with a sessionKey that expired on 2026-12-07 04:38 UTC, C with one far off.
    private func fixture() throws -> ClaudeFixture {
        let f = try ClaudeFixture(signedIn: B)
        var b = try f.saveSignedIn(email: "toycrane4@example.com")
        b.signIn.cookies = b.signIn.cookies.map { row in
            var row = row
            if row["name"]?.text == "sessionKey" { row["expires_utc"] = .integer("13441091900869437") }
            return row
        }
        try f.store.save(b)
        try f.signIn(C, token: "tok-C")
        try f.saveSignedIn(email: "toycrane2@example.com")
        try f.signIn(A, token: "tok-A")
        try f.saveSignedIn(email: "toycrane1@example.com")
        return f
    }

    private func context(_ f: ClaudeFixture, _ requests: Requests, now: Date) -> AgentContext {
        AgentContext(claude: f.claude, store: f.store,
                     usage: UsageReader(cache: UsageCache(file: f.app.usageCache),
                                        client: UsageClient(protocolClasses: [UsageStub.self], userAgent: "test", key: { Data(count: 16) }),
                                        claude: f.claude),
                     environment: [:], now: { now },
                     status: { StatusFacts(claudeRunning: true, menuBarAppRunning: true, workingSessions: 0, syncPreview: "-") },
                     requestSwitch: { request, _ in requests.sent.append(request); return .success(requests.answer) })
    }

    private func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    let now = ISO8601DateFormatter().date(from: "2026-12-08T07:00:00Z")!

    @Test func switchingToAnExpiredAccountIsRefusedBeforeTheAppIsAskedEvenWithForce() async throws {
        let f = try fixture()
        let requests = Requests()
        let day = UsageText.day(ISO8601DateFormatter().date(from: "2026-12-07T04:38:20Z")!)

        for arguments in [["switch", "toycrane4@example.com"], ["switch", "toycrane4@example.com", "--force"]] {
            let out = await AgentCommand.run(arguments, context(f, requests, now: now))
            #expect(out.code == 2)
            #expect(out.text == "Acme · toycrane4 로그인이 \(day)에 만료돼 전환하지 않았습니다.\nrota 설정 창에서 이 계정에 다시 로그인해 주세요.")
        }
        #expect(requests.sent.isEmpty)

        let out = await AgentCommand.run(["switch", "toycrane4@example.com", "--json"], context(f, requests, now: now))
        let body = json(out.text)
        #expect(body["refusal"] as? String == "loginExpired")
        #expect(body["result"] as? String == "refused")
        #expect(body["expiredAt"] as? String == "2026-12-07T04:38:20Z")
    }

    @Test func theAppsOwnRefusalReadsTheSameWay() async throws {
        let f = try fixture()
        let requests = Requests()
        requests.answer = .refused(.loginExpired)
        // The command found the account usable a moment before the app refused it.
        let out = await AgentCommand.run(["switch", "toycrane2@example.com"], context(f, requests, now: now))
        #expect(out.code == 2)
        #expect(out.text == Refusal.loginExpired.message)
    }

    @Test func switchBestSkipsAnExpiredAccount() async throws {
        let f = try fixture()
        let requests = Requests()
        let cache = UsageCache(file: f.app.usageCache)
        func usage(_ s: Double) -> UsageSnapshot {
            UsageSnapshot(usage: Usage(session: .init(used: s, resetsAt: nil), week: .init(used: 10, resetsAt: nil)), fetchedAt: now)
        }
        cache.store(A, usage(90)); cache.store(B, usage(1)); cache.store(C, usage(50))

        let out = await AgentCommand.run(["switch", "--best"], context(f, requests, now: now))

        #expect(out.code == 0)
        #expect(requests.sent.map(\.accountId) == [C])
    }

    @Test func accountsAndStatusShowTheState() async throws {
        let f = try fixture()
        let requests = Requests()
        let day = UsageText.day(ISO8601DateFormatter().date(from: "2026-12-07T04:38:20Z")!)

        let text = await AgentCommand.run(["accounts"], context(f, requests, now: now)).text
        let line = try #require(text.split(separator: "\n").first { $0.contains("toycrane4") })
        #expect(line.hasSuffix("데스크톱 로그인 만료 (\(day))"))
        #expect(!(text.split(separator: "\n").first { $0.contains("toycrane1") } ?? "").contains("로그인"))

        let accounts = json(await AgentCommand.run(["accounts", "--json"], context(f, requests, now: now)).text)["accounts"] as? [[String: Any]] ?? []
        let expired = accounts.first { $0["accountId"] as? String == B }?["desktopSignIn"] as? [String: Any]
        #expect(expired?["state"] as? String == "expired")
        #expect(expired?["expiresAt"] as? String == "2026-12-07T04:38:20Z")

        let status = json(await AgentCommand.run(["status", "--json"], context(f, requests, now: now)).text)
        let signIns = status["desktopSignIns"] as? [[String: Any]] ?? []
        #expect(signIns.first { $0["accountId"] as? String == B }?["state"] as? String == "expired")
        #expect(signIns.first { $0["accountId"] as? String == A }?["state"] as? String == "ok")
        let statusText = await AgentCommand.run(["status"], context(f, requests, now: now)).text
        #expect(statusText.contains("toycrane4  데스크톱 로그인 만료 (\(day))"))
    }
}
