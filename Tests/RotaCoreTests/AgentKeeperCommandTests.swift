import Foundation
import Testing
@testable import RotaCore

private let A = ClaudeFixture.a
private let B = ClaudeFixture.b
private let C = ClaudeFixture.c

@Suite("Agent command line: Remote Control and the automatic switch", .serialized)
struct AgentKeeperCommandTests {

    /// A signed in; A, B and C saved; B and C have CLI sign-ins (the stand-in reports them through status).
    private func setUp() throws -> (ClaudeFixture, KeeperFixture) {
        let f = try ClaudeFixture(signedIn: C)
        try f.saveSignedIn(email: "carol@example.com")
        usleep(3000)
        try f.signIn(B, token: "tok-B")
        try f.saveSignedIn(email: "bob@example.com")
        usleep(3000)
        try f.signIn(A, token: "tok-A")
        try f.saveSignedIn(email: "alice@example.com")
        return (f, try KeeperFixture())
    }

    private func context(_ f: ClaudeFixture, _ k: KeeperFixture, _ app: AppStandIn, facts: KeeperFacts? = nil,
                         cli: CLIAccounts? = nil, now: Date = Date()) -> AgentContext {
        let supervisor = k.supervisor()
        let keeperFacts = facts ?? KeeperFacts(folders: supervisor.views(), carried: [], state: KeeperStore(file: k.app.keeper).load())
        return AgentContext(claude: f.claude, store: f.store,
                            usage: UsageReader(cache: UsageCache(file: f.app.usageCache),
                                               client: UsageClient(protocolClasses: [UsageStub.self], userAgent: "test", key: { Data(count: 16) }),
                                               claude: f.claude),
                            environment: [:], now: { now },
                            status: { StatusFacts(claudeRunning: true, menuBarAppRunning: true, workingSessions: 0, syncPreview: "-") },
                            requestSwitch: { request, wait in app.requests.append((request, wait)); return app.answer },
                            cli: cli, keeper: { keeperFacts }, workingDirectory: k.home)
    }

    /// The CLI signed out, with saved CLI sign-ins kept in memory.
    private func cliAccounts(_ f: ClaudeFixture) throws -> (CLIAccounts, MemorySecrets) {
        let paths = CLIPaths(configHome: f.root.appendingPathComponent("home/.claude"), globalConfig: f.root.appendingPathComponent("home/.claude.json"))
        try FileManager.default.createDirectory(at: paths.configHome, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: paths.globalConfig)
        let secrets = MemorySecrets()
        return (CLIAccounts(paths: paths, credentials: FakeCLICredentials(), saved: secrets, store: f.store), secrets)
    }

    private func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    // Acceptance 17 (the command's part): `rota rc on <path>` asks the menu bar app to put the folder on the list.
    @Test func rcOnHandsTheFolderToTheMenuBarApp() async throws {
        let (f, k) = try setUp()
        let dearly = try k.repo("dearly")
        let app = AppStandIn()

        let out = await AgentCommand.run(["rc", "on", "code/dearly"], context(f, k, app))

        #expect(out.code == 0)
        #expect(app.requests.map(\.request) == [.rc(true, folder: dearly.path)])
        #expect(app.requests.first?.wait == true)
        #expect(out.text.contains("dearly을(를) 켰습니다"))
    }

    // rota-agent-skill: `--trust` asks the menu bar app to write the folder's trust first, and says what it did.
    @Test func rcOnWithTrustAsksTheAppForTrustAndReportsIt() async throws {
        let (f, k) = try setUp()
        let dearly = try k.repo("dearly")
        let app = AppStandIn()
        app.answer = .success(.done(error: nil, trust: .written))

        let out = await AgentCommand.run(["rc", "on", "code/dearly", "--trust", "--json"], context(f, k, app))

        #expect(out.code == 0)
        #expect(app.requests.map(\.request) == [.rc(true, folder: dearly.path, trust: true)])
        #expect(json(out.text)["trust"] as? String == "written")

        app.answer = .success(.done(error: nil, trust: .already))
        let text = await AgentCommand.run(["rc", "on", "code/dearly", "--trust"], context(f, k, app)).text
        #expect(text.contains("이미 신뢰"))
    }

    @Test func trustGoesOnlyWithRcOn() async throws {
        let (f, k) = try setUp()
        try k.repo("nexus")
        let app = AppStandIn()
        for args in [["rc", "off", "nexus", "--trust"], ["rc", "remove", "nexus", "--trust"], ["auto", "on", "--trust"], ["status", "--trust"]] {
            let out = await AgentCommand.run(args, context(f, k, app))
            #expect(out.code == AgentCommand.Exit.error, "\(args)")
            #expect(out.text.contains("--trust"), "\(args)")
        }
        #expect(app.requests.isEmpty)
    }

    // 2026-12-07: no fixed root. A bare name finds a listed folder, and is otherwise a path from where the command runs.
    @Test func rcOnFindsAListedFolderByNameAndLooksUnderNoFixedRoot() async throws {
        let (f, k) = try setUp()
        let dearly = try k.repo("dearly")
        try k.folders.add(dearly, home: k.home)
        k.folders.turnOff(dearly.path)
        let nexus = try k.repo("nexus")
        let app = AppStandIn()

        _ = await AgentCommand.run(["rc", "on", "dearly"], context(f, k, app))
        _ = await AgentCommand.run(["rc", "on", "nexus"], context(f, k, app))

        #expect(app.requests.map(\.request) == [.rc(true, folder: dearly.path),
                                                .rc(true, folder: Paths.canonical(k.home.appendingPathComponent("nexus")))])
        #expect(app.requests.last?.request.folder != nexus.path)
    }

    // Review: a new folder where the command runs wins over a listed folder with the same name.
    @Test func rcOnPrefersAnExistingFolderOverAListedOneWithTheSameName() async throws {
        let (f, k) = try setUp()
        let listed = try k.repo("api")
        try k.folders.add(listed, home: k.home)
        let here = k.home.appendingPathComponent("api")
        try FileManager.default.createDirectory(at: here.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let app = AppStandIn()

        _ = await AgentCommand.run(["rc", "on", "api"], context(f, k, app))

        #expect(app.requests.map(\.request) == [.rc(true, folder: Paths.canonical(here))])
    }

    @Test func rcRemoveNeedsAFolderOnTheListAndHandsItToTheApp() async throws {
        let (f, k) = try setUp()
        let nexus = try k.repo("nexus")
        try k.folders.add(nexus, home: k.home)
        let app = AppStandIn()

        let missing = await AgentCommand.run(["rc", "remove", "dearly"], context(f, k, app))
        #expect(missing.code == 1)
        #expect(app.requests.isEmpty)

        let out = await AgentCommand.run(["rc", "remove", "nexus"], context(f, k, app))
        #expect(out.code == 0)
        #expect(app.requests.map(\.request) == [.rcRemove(folder: nexus.path)])
        #expect(out.text.contains("nexus을(를) 목록에서 뺐습니다"))
    }

    @Test func rcOnShowsTheAppsReasonWhenTheFolderIsNotARepository() async throws {
        let (f, k) = try setUp()
        let notes = try k.folder("notes")
        let app = AppStandIn()
        app.answer = .success(.done(error: RCFolderError.notRepository(notes.path).message))

        let out = await AgentCommand.run(["rc", "on", "notes"], context(f, k, app))

        #expect(out.code == 1)
        #expect(out.text.contains("git 저장소가 아닙니다"))
    }

    @Test func rcOffNeedsAFolderOnTheListAndHandsItToTheApp() async throws {
        let (f, k) = try setUp()
        let nexus = try k.repo("nexus")
        try k.folders.add(nexus, home: k.home)
        let app = AppStandIn()

        let missing = await AgentCommand.run(["rc", "off", "dearly"], context(f, k, app))
        #expect(missing.code == 1)
        #expect(app.requests.isEmpty)

        let out = await AgentCommand.run(["rc", "off", "nexus", "--json"], context(f, k, app))
        #expect(out.code == 0)
        #expect(app.requests.map(\.request) == [.rc(false, folder: nexus.path)])
        #expect(json(out.text)["result"] as? String == "done")
    }

    // Acceptance 17: the list as `rota rc list` shows it, with each server's state and account, and folders that are off.
    @Test func rcListShowsEachFolderWithItsState() async throws {
        let (f, k) = try setUp()
        let nexus = try k.repo("nexus")
        let dearly = try k.repo("dearly")
        let arrowly = try k.repo("arrowly")
        let folders = [RCServerView(folder: RCFolder(path: nexus.path, addedAt: 1), state: .running, account: A),
                       RCServerView(folder: RCFolder(path: dearly.path, addedAt: 2), state: .needsTrust),
                       RCServerView(folder: RCFolder(path: arrowly.path, addedAt: 3, isOn: false), state: .off)]
        let facts = KeeperFacts(folders: folders, carried: [], state: KeeperState())

        let text = await AgentCommand.run(["rc", "list"], context(f, k, AppStandIn(), facts: facts)).text
        #expect(text.contains("nexus  실행 중 · Acme · alice"))
        #expect(text.contains("dearly  확인 필요 · 터미널에서 한 번 승인하면 시작됩니다"))
        #expect(text.contains("arrowly  꺼짐"))
        #expect(!text.contains("~/code의"))

        let body = json(await AgentCommand.run(["rc", "list", "--json"], context(f, k, AppStandIn(), facts: facts)).text)
        let rows = body["folders"] as? [[String: Any]] ?? []
        #expect(rows.map { $0["state"] as? String } == ["running", "needsTrust", "off"])
        #expect((rows.first?["account"] as? [String: Any])?["accountId"] as? String == A)
        #expect(body["otherRepositories"] == nil)
    }

    @Test func autoOnAndOffAreHandedToTheApp() async throws {
        let (f, k) = try setUp()
        let app = AppStandIn()
        #expect(await AgentCommand.run(["auto", "on"], context(f, k, app)).code == 0)
        #expect(await AgentCommand.run(["auto", "off"], context(f, k, app)).code == 0)
        #expect(app.requests.map(\.request) == [.auto(true), .auto(false)])
        #expect(await AgentCommand.run(["auto"], context(f, k, app)).code == 1)
    }

    // Acceptance 11 and 18: status shows the automatic switch, the next in line, why it does not switch, each
    // folder's state and account, the reopened conversations and the last automatic switch.
    @Test func statusReportsTheAutomaticSwitchFoldersAndCarriedConversations() async throws {
        let (f, k) = try setUp()
        let now = Date()
        let cache = UsageCache(file: f.app.usageCache)
        cache.store(A, UsageSnapshot(usage: Usage(session: .init(used: 100, resetsAt: nil), week: .init(used: 40, resetsAt: nil)), fetchedAt: now))
        cache.store(B, UsageSnapshot(usage: Usage(session: .init(used: 100, resetsAt: nil), week: .init(used: 10, resetsAt: nil)), fetchedAt: now))
        cache.store(C, UsageSnapshot(usage: Usage(session: .init(used: 20, resetsAt: nil), week: .init(used: 100, resetsAt: nil)), fetchedAt: now))
        var state = KeeperState()
        state.autoSwitch = true
        state.lastSwitch = AutoSwitchEvent(at: now.addingTimeInterval(-3600), from: C, to: A, reason: .session, carried: 2)
        let nexus = try k.repo("nexus")
        let facts = KeeperFacts(
            folders: [RCServerView(folder: RCFolder(path: nexus.path, addedAt: 1), state: .running, account: A)],
            carried: [CarriedSession(sessionId: "11111111-1111-4111-8111-111111111111", folder: nexus.path + "/.claude/worktrees/bridge-cse_1",
                                     title: "Plan the memory layout", pid: 1, startTime: 1, launchedAt: now, account: A)],
            state: state)
        let (cli, secrets) = try cliAccounts(f)
        for id in [B, C] { try secrets.save(id, Data("{\"claudeAiOauth\":{\"accessToken\":\"tok-\(id.prefix(1))\"}}".utf8)) }

        let text = await AgentCommand.run(["status"], context(f, k, AppStandIn(), facts: facts, cli: cli, now: now)).text
        #expect(text.contains("자동 전환: 켜짐"))
        #expect(text.contains("다음 순번: 없음"))
        #expect(text.contains("전환하지 않는 이유: 지금 계정이 5H 한도에 닿았지만 다른 계정이 모두 한도에 닿았거나 로그인이 만료됐거나 CLI 로그인이 없어 전환하지 않습니다."))
        #expect(text.contains("Acme · carol → Acme · alice (5H 한도), 이어 붙인 대화 2개"))
        #expect(text.contains("nexus  실행 중 · Acme · alice"))
        #expect(text.contains("이어 붙인 대화 1개:"))
        #expect(text.contains("nexus · Plan the memory layout"))

        let body = json(await AgentCommand.run(["status", "--json"], context(f, k, AppStandIn(), facts: facts, cli: cli, now: now)).text)
        let auto = body["autoSwitch"] as? [String: Any] ?? [:]
        #expect(auto["enabled"] as? Bool == true)
        #expect(auto["next"] is NSNull)
        #expect(auto["decision"] as? String == "noTarget")
        #expect((auto["lastSwitch"] as? [String: Any])?["carriedConversations"] as? Int == 2)
        let remote = body["remoteControl"] as? [String: Any] ?? [:]
        #expect((remote["folders"] as? [[String: Any]])?.first?["state"] as? String == "running")
        #expect((remote["carriedConversations"] as? [[String: Any]])?.first?["title"] as? String == "nexus · Plan the memory layout")

        // Once C's week frees up, it is the next in line.
        cache.store(C, UsageSnapshot(usage: Usage(session: .init(used: 20, resetsAt: nil), week: .init(used: 50, resetsAt: nil)), fetchedAt: now))
        let later = await AgentCommand.run(["status"], context(f, k, AppStandIn(), facts: facts, cli: cli, now: now)).text
        #expect(later.contains("다음 순번: Acme · carol"))
    }

    // Acceptance 18: no output carries a sign-in.
    @Test func noKeeperOutputContainsACredential() async throws {
        let (f, k) = try setUp()
        try k.repo("nexus")
        let (cli, secrets) = try cliAccounts(f)
        try secrets.save(B, Data("{\"claudeAiOauth\":{\"accessToken\":\"tok-secret\"}}".utf8))
        var outputs: [String] = []
        for args in [["status"], ["status", "--json"], ["rc", "list"], ["rc", "list", "--json"], ["rc", "on", "nexus"],
                     ["auto", "on", "--json"], ["help"]] {
            outputs.append(await AgentCommand.run(args, context(f, k, AppStandIn(), cli: cli)).text)
        }
        for text in outputs {
            #expect(!text.contains("sk-"), "\(text)")
            #expect(!text.contains("tok-"), "\(text)")
        }
    }

    @Test func helpNamesTheNewCommands() async throws {
        let (f, k) = try setUp()
        let text = await AgentCommand.run(["help"], context(f, k, AppStandIn())).text
        for word in ["rc list", "rc on <폴더>", "rc off <폴더>", "auto on|off"] { #expect(text.contains(word)) }
    }

    @Test func aRequestWithoutAnActionIsASwitch() throws {
        let old = try JSONDecoder().decode(ControlRequest.self, from: Data(#"{"accountId":"x","force":true,"insideDesktop":false}"#.utf8))
        #expect(old.action == .switchAccount)
        #expect(old.force)
        let new = try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(ControlRequest.rc(true, folder: "/a")))
        #expect(new == .rc(true, folder: "/a"))
        let remove = try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(ControlRequest.rcRemove(folder: "/a")))
        #expect(remove == .rcRemove(folder: "/a"))
    }
}
