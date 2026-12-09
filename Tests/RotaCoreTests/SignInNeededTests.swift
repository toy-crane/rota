import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b
private let C = ClaudeFixture.c

/// docs/specs/sign-in-needed/spec.md: each account's CLI sign-in state, the switches it changes, its notices and output.
@Suite("CLI sign-in state")
struct CLISignInStateTests {
    static let seoul = DesktopSignInTests.seoul
    var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = Self.seoul; return c }
    /// The prototype's "today": 2026-12-23 10:12 in Seoul.
    let now = DesktopSignInTests.date(2026, 12, 23, 10, 12)
    func date(_ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, year: Int = 2026) -> Date { DesktopSignInTests.date(year, m, d, h, min) }

    // AC1, AC2: ok, expiring within 7 calendar days, expired, missing.
    @Test func theStateFollowsTheSavedSignInsEnd() {
        let signIns = CLISignIns(saved: [A, B, C, "plain", "far"],
                                 expiries: [A: date(12, 28, 8, 40), B: date(12, 21), C: date(12, 30, 23, 59), "far": date(12, 31)])
        #expect(signIns.state(of: A, now: now, calendar: calendar) == .expiring(expiresAt: date(12, 28, 8, 40), daysLeft: 5))
        #expect(signIns.state(of: B, now: now, calendar: calendar) == .expired(at: date(12, 21)))
        #expect(signIns.state(of: C, now: now, calendar: calendar) == .expiring(expiresAt: date(12, 30, 23, 59), daysLeft: 7))
        #expect(signIns.state(of: "far", now: now, calendar: calendar) == .ok)
        #expect(signIns.state(of: "plain", now: now, calendar: calendar) == .ok)
        #expect(signIns.state(of: "none", now: now, calendar: calendar) == .missing)
        #expect(signIns.usable(now: now) == [A, C, "plain", "far"])
    }

    @Test func theEndIsReadFromTheSignInsRefreshTokenExpiresAt() {
        let entry = Data(#"{"claudeAiOauth":{"refreshToken":"x","refreshTokenExpiresAt":1798959147324},"oauthAccount":{}}"#.utf8)
        #expect(CLISignIn.expiresAt(entry) == Date(timeIntervalSince1970: 1_798_959_147.324))
        #expect(CLISignIn.expiresAt(Data(#"{"claudeAiOauth":{"refreshToken":"x"}}"#.utf8)) == nil)
    }

    @Test func theCommandLineMarkNamesThePart() {
        #expect(CLISignIn.mark(.expiring(expiresAt: date(12, 28, 8, 40), daysLeft: 5), timeZone: Self.seoul) == "CLI 로그인 5일 남음 (12월 28일)")
        #expect(CLISignIn.mark(.expired(at: date(12, 21)), timeZone: Self.seoul) == "CLI 로그인 만료 (12월 21일)")
        #expect(CLISignIn.mark(.missing) == "CLI 로그인 없음")
        #expect(CLISignIn.mark(.ok) == nil)
        #expect(DesktopSignIn.mark(.expired(at: date(12, 7)), timeZone: Self.seoul) == "데스크톱 로그인 만료 (12월 7일)")
    }

    // MARK: notices

    func account(_ id: String, _ email: String, desktopEnds: Date? = nil) -> SavedAccount {
        DesktopSignInTests().account(id, email: email, expires: desktopEnds)
    }

    // AC9: CLI expiring, expired, missing; the CLI account's own expiry says what stops.
    @Test func cliNoticesGoOutOncePerAccountPartAndEnd() {
        let accounts = [account(A, "toycrane2@x"), account(B, "toycrane@x"), account(C, "toycrane3@x")]
        let cli = CLISignIns(saved: [A, B], expiries: [A: date(12, 28, 8, 40), B: date(12, 21)])

        let first = SignInNotices.due(accounts: accounts, current: A, now: now, sent: [:], cli: cli, cliAccount: A, calendar: calendar)
        #expect(first.notices == [
            Notice(title: "ODD · toycrane CLI 로그인이 만료됐습니다", body: "다시 로그인하기 전까지 CLI는 이 계정으로 옮기지 않습니다.", opens: .panel),
            Notice(title: "ODD · toycrane2 CLI 로그인이 5일 뒤 만료됩니다", body: "12월 28일 08:40에 끝납니다.", opens: .panel),
            Notice(title: "ODD · toycrane3 CLI 로그인이 없습니다", body: "로그인하기 전까지 CLI는 이 계정으로 옮기지 않습니다.", opens: .panel),
        ])
        #expect(SignInNotices.due(accounts: accounts, current: A, now: now, sent: first.sent, cli: cli, cliAccount: A,
                                  calendar: calendar).notices.isEmpty)

        // Six days on, the CLI account's own sign-in has ended.
        let later = SignInNotices.due(accounts: accounts, current: A, now: date(12, 29), sent: first.sent, cli: cli, cliAccount: A,
                                      calendar: calendar)
        #expect(later.notices == [Notice(title: "ODD · toycrane2 CLI 로그인이 만료됐습니다",
                                         body: "CLI와 Remote Control이 이 계정으로 일하지 못합니다.", opens: .panel)])
    }

    // AC9: a missing sign-in is told once; once saved its record goes, so missing again is told again.
    @Test func aMissingNoticeIsForgottenOnceTheSignInIsSaved() {
        let accounts = [account(A, "toycrane2@x"), account(C, "toycrane3@x")]
        let missing = CLISignIns(saved: [A])
        let first = SignInNotices.due(accounts: accounts, current: A, now: now, sent: [:], cli: missing, calendar: calendar)
        #expect(first.notices.map(\.title) == ["ODD · toycrane3 CLI 로그인이 없습니다"])

        let saved = SignInNotices.due(accounts: accounts, current: A, now: now, sent: first.sent, cli: CLISignIns(saved: [A, C]),
                                      calendar: calendar)
        #expect(saved.notices.isEmpty)
        #expect(SignInNotices.due(accounts: accounts, current: A, now: now, sent: saved.sent, cli: missing,
                                  calendar: calendar).notices.map(\.title) == ["ODD · toycrane3 CLI 로그인이 없습니다"])
    }

    @Test func anAccountBeingAddedIsNotToldItsSignInIsMissing() {
        let accounts = [account(A, "toycrane2@x"), account(C, "toycrane3@x")]
        let due = SignInNotices.due(accounts: accounts, current: A, now: now, sent: [:], cli: CLISignIns(saved: [A]), adding: C,
                                    calendar: calendar)
        #expect(due.notices.isEmpty)
        #expect(due.sent[C] == nil)
    }

    // AC9: the same kind for two or more accounts in one check goes out as one notice.
    @Test func theSameNewsForSeveralAccountsIsOneNotice() {
        let accounts = [account(A, "toycrane2@x"), account(B, "toycrane@x"), account(C, "toycrane1@x")]
        let cli = CLISignIns(saved: [A, B, C], expiries: [A: date(12, 28), B: date(12, 26), C: date(12, 27)])
        let due = SignInNotices.due(accounts: accounts, current: A, now: now, sent: [:], cli: cli, cliAccount: A, calendar: calendar)
        #expect(due.notices == [Notice(title: "CLI 로그인 3개가 곧 만료됩니다", body: "ODD · toycrane, ODD · toycrane1, ODD · toycrane2",
                                       opens: .panel)])
        #expect(due.sent.count == 3)
    }

    // AC10: Desktop notices name the part; a missing Desktop sign-in is told too.
    @Test func desktopNoticesNameThePart() {
        var incomplete = account(C, "toycrane3@x")
        incomplete.signIn.config = [:]
        let accounts = [account(A, "toycrane2@x"), account(B, "toycrane1@x", desktopEnds: date(12, 26, 19, 51)), incomplete]
        let due = SignInNotices.due(accounts: accounts, current: A, now: now, sent: [:], cli: CLISignIns(saved: [A, B, C]),
                                    calendar: calendar)
        #expect(due.notices == [
            Notice(title: "ODD · toycrane1 데스크톱 로그인이 3일 뒤 만료됩니다", body: "11월 30일 뒤로 이 계정을 쓰지 않았습니다.", opens: .panel),
            Notice(title: "ODD · toycrane3 데스크톱 로그인이 없습니다", body: "로그인하기 전까지 이 계정으로 전환하지 않습니다.", opens: .panel),
        ])
        #expect(Notices.signInExpired("ODD · toycrane4").title == "ODD · toycrane4 데스크톱 로그인이 만료됐습니다")
    }
}

@Suite("CLI sign-in state in switches and the command line", .serialized)
struct CLISignInSwitchTests {
    let past = Date(timeIntervalSinceNow: -2 * 86_400)
    let later = Date(timeIntervalSinceNow: 20 * 86_400)

    // AC1: the CLI account's live sign-in and the other saved ones each carry their end.
    @Test func theSavedSignInsCarryTheirEnds() throws {
        let (x, _, _) = try CLIFixture.twoAccountsWithCLI()
        try x.cliSignIn(A, token: "A2", endsAt: later)
        x.cli.saveCurrent()

        let signIns = x.cli.signIns()

        #expect(signIns.saved == [A, B])
        #expect(signIns.expiries[A].map { Int($0.timeIntervalSince1970) } == Int(later.timeIntervalSince1970))
        #expect(signIns.expiries[B] == nil)
    }

    // AC7: an ended CLI sign-in is never put in the CLI; the switch leaves the CLI as it was.
    @Test func anEndedCLISignInIsTreatedAsMissingWhenSwitching() async throws {
        let x = try CLIFixture(signedIn: B)
        let b = try x.f.saveSignedIn()
        try x.cliSignIn(B, token: "B", endsAt: past)
        x.cli.saveCurrent()
        try x.f.signIn(A, token: "tok-A")
        try x.f.saveSignedIn()
        try x.cliSignIn(A, token: "A", endsAt: later)
        x.cli.saveCurrent()
        let itemBefore = x.credentials.item.get()
        let configBefore = try Data(contentsOf: x.paths.globalConfig)

        let result = await x.switcher.switchTo(b)

        #expect(result.error == nil)
        #expect(result.cli == .notSaved(cli: .account(Identity(account: A, org: ClaudeFixture.org))))
        #expect(x.credentials.item.get() == itemBefore)
        #expect(try Data(contentsOf: x.paths.globalConfig) == configBefore)
    }

    // AC4: signing the CLI account in again puts the new sign-in where the running CLI reads it.
    @Test func aSignInReceivedForTheCLIAccountGoesInPlace() throws {
        let (x, _, _) = try CLIFixture.twoAccountsWithCLI()
        try x.cliSignIn(A, token: "A-old", endsAt: past)
        x.cli.saveCurrent()
        let received = try JSONSerialization.data(withJSONObject: [
            "claudeAiOauth": ["accessToken": "cli-A-new", "refreshToken": "rt-A-new", "expiresAt": 1,
                              "refreshTokenExpiresAt": Int64(later.timeIntervalSince1970 * 1000)],
            "oauthAccount": ["accountUuid": A, "organizationUuid": ClaudeFixture.org, "emailAddress": "aaaa@example.com",
                             "displayName": "new"],
        ])

        try x.cli.saveReceived(A, received)

        #expect(x.cliRefreshToken == "rt-A-new")
        #expect(((x.item["mcpOAuth"] as? [String: Any])?["server|1"] as? [String: Any])?["accessToken"] as? String == "mcp-keep")
        #expect((x.globalConfig["oauthAccount"] as? [String: Any])?["displayName"] as? String == "new")
        #expect(x.globalConfig["numStartups"] as? Int == 5)
        #expect(x.cli.signIns().state(of: A, now: Date()) == .ok)
        // Nothing was left locked for Claude Code.
        #expect(!FileManager.default.fileExists(atPath: x.paths.refreshLock.path))
        #expect(!FileManager.default.fileExists(atPath: x.paths.configLock.path))
    }

    @Test func aSignInReceivedForAnotherAccountLeavesTheCLIAlone() throws {
        let (x, _, _) = try CLIFixture.twoAccountsWithCLI()
        let itemBefore = x.credentials.item.get()
        let received = try JSONSerialization.data(withJSONObject: [
            "claudeAiOauth": ["refreshToken": "rt-B-new"],
            "oauthAccount": ["accountUuid": B, "organizationUuid": ClaudeFixture.org],
        ])

        try x.cli.saveReceived(B, received)

        #expect(x.credentials.item.get() == itemBefore)
        #expect(x.cliAccount == A)
    }

    private func context(_ x: CLIFixture, sent: Locked<[String]>) -> AgentContext {
        AgentContext(claude: x.f.claude, store: x.f.store,
                     usage: UsageReader(cache: UsageCache(file: x.f.app.usageCache),
                                        client: UsageClient(protocolClasses: [UsageStub.self], userAgent: "t", key: { Data(count: 16) }),
                                        claude: x.f.claude),
                     environment: [:],
                     status: { StatusFacts(claudeRunning: true, menuBarAppRunning: true, workingSessions: 0, syncPreview: "-") },
                     requestSwitch: { request, _ in sent.set(sent.get() + [request.accountId]); return .success(.done(error: nil)) },
                     cli: x.cli)
    }

    /// Claude and the CLI on A; B's CLI sign-in ended two days ago; C has none.
    private func threeAccounts() throws -> CLIFixture {
        let (x, _, _) = try CLIFixture.twoAccountsWithCLI()
        try x.cliSignIn(B, token: "B", endsAt: past)
        x.cli.saveCurrent()
        try x.cliSignIn(A, token: "A", endsAt: later)
        x.cli.saveCurrent()
        try x.f.signIn(C, token: "tok-C")
        try x.f.saveSignedIn()
        try x.f.signIn(A, token: "tok-A")
        return x
    }

    // AC11
    @Test func accountsAndStatusShowEachCLISignIn() async throws {
        let x = try threeAccounts()
        let sent = Locked<[String]>([])
        let names = displayNames(x.f.store.all())
        let day = UsageText.day(past)

        let text = await AgentCommand.run(["accounts"], context(x, sent: sent)).text
        func line(_ id: String) -> String { text.split(separator: "\n").first { $0.contains(id) }.map(String.init) ?? "" }
        #expect(line(B).hasSuffix("CLI 로그인 만료 (\(day))"))
        #expect(line(C).hasSuffix("CLI 로그인 없음"))
        #expect(!line(A).contains("로그인"))

        let rows = (try JSONSerialization.jsonObject(with: Data(await AgentCommand.run(["accounts", "--json"], context(x, sent: sent)).text.utf8))
                    as? [String: Any])?["accounts"] as? [[String: Any]] ?? []
        let b = rows.first { $0["accountId"] as? String == B }?["cliSignIn"] as? [String: Any]
        #expect(b?["state"] as? String == "expired")
        #expect(b?["expiresAt"] as? String != nil)
        #expect((rows.first { $0["accountId"] as? String == C }?["cliSignIn"] as? [String: Any])?["state"] as? String == "missing")

        let status = (try JSONSerialization.jsonObject(with: Data(await AgentCommand.run(["status", "--json"], context(x, sent: sent)).text.utf8))
                      as? [String: Any]) ?? [:]
        let cliSignIns = status["cliSignIns"] as? [[String: Any]] ?? []
        #expect(cliSignIns.map { $0["state"] as? String } == [A, B, C].sorted { names[$0]! < names[$1]! }.map {
            [A: "ok", B: "expired", C: "missing"][$0]
        })
        #expect(cliSignIns.first { $0["accountId"] as? String == B }?["name"] as? String == names[B])
        let statusText = await AgentCommand.run(["status"], context(x, sent: sent)).text
        #expect(statusText.contains("\(names[B]!)  CLI 로그인 만료 (\(day))"))
    }

    // AC7: a switch to an account whose CLI sign-in ended says the CLI stayed and where to sign in again.
    @Test func switchingToAnAccountWhoseCLISignInEndedSaysTheCLIStayed() async throws {
        let x = try threeAccounts()
        let sent = Locked<[String]>([])
        let names = displayNames(x.f.store.all())

        let out = await AgentCommand.run(["switch", B], context(x, sent: sent))

        #expect(out.code == 0)
        #expect(sent.get() == [B])
        #expect(out.text == """
            \(names[B]!) 계정으로 전환했습니다.
            CLI 로그인이 \(UsageText.day(past))에 만료돼 CLI는 \(names[A]!)에 남았습니다.
            rota 메뉴의 로그인 필요에서 이 계정의 CLI에 다시 로그인해 주세요.
            """)
    }

    // AC8: `--best` passes over an account whose CLI sign-in ended.
    @Test func switchBestSkipsAnEndedCLISignIn() async throws {
        let x = try threeAccounts()
        let sent = Locked<[String]>([])
        let cache = UsageCache(file: x.f.app.usageCache)
        func usage(_ s: Double) -> UsageSnapshot {
            UsageSnapshot(usage: Usage(session: .init(used: s, resetsAt: nil), week: .init(used: 10, resetsAt: nil)), fetchedAt: Date())
        }
        cache.store(A, usage(90)); cache.store(B, usage(1)); cache.store(C, usage(50))

        let out = await AgentCommand.run(["switch", "--best"], context(x, sent: sent))

        #expect(out.code == 0)
        #expect(sent.get() == [C])
    }

    // AC8: the automatic switch's next in line passes over it too.
    @Test func theNextInLinePassesOverAnEndedCLISignIn() throws {
        let x = try threeAccounts()
        let accounts = x.f.store.all()
        func reading(_ s: Double) -> UsageReading {
            UsageReading(usage: Usage(session: .init(used: s, resetsAt: nil), week: .init(used: 10, resetsAt: nil)), readAt: Date())
        }
        let usable = x.cli.signIns().usable(now: Date())
        #expect(NextInLine.pick(from: accounts, current: A, usage: [A: reading(100), B: reading(1), C: reading(5)],
                                cliSaved: usable, now: Date()) == nil)
    }
}
