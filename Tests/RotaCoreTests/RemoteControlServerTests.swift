import Darwin
import Foundation
import Testing
@testable import RotaCore

@Suite("RC folder list")
struct RCFolderListTests {
    @Test func aGitRepositoryGoesOnTheListOnceAndANonRepositoryIsRefusedWithItsReason() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        let notes = try f.folder("notes")

        try f.folders.add(nexus, home: f.home)
        try f.folders.add(nexus, home: f.home)
        #expect(f.folders.all().map(\.name) == ["nexus"])

        #expect(throws: RCFolderError.notRepository(notes.path)) { try f.folders.add(notes, home: f.home) }
        #expect(RCFolderError.notRepository(notes.path).message.contains("git 저장소가 아닙니다"))
        #expect(f.folders.all().map(\.name) == ["nexus"])
    }

    // 2026-12-07: the list starts empty, even with repositories around; nothing is filled in from a fixed folder.
    @Test func theListStartsEmptyAndHoldsOnlyAddedFolders() throws {
        let f = try KeeperFixture()
        try f.repo("dearly"); try f.repo("arrowly")
        #expect(f.folders.all().isEmpty)
        try f.folders.add(try f.repo("nexus"), home: f.home)
        #expect(f.folders.all().map(\.name) == ["nexus"])
    }

    // Off keeps a folder on the list; removing takes it off; adding it again turns it on.
    @Test func turningOffKeepsAFolderAndRemovingTakesItOff() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus"), dearly = try f.repo("dearly")
        try f.folders.add(nexus, home: f.home)
        try f.folders.add(dearly, home: f.home)

        f.folders.turnOff(nexus.path)
        #expect(f.folders.all().map(\.isOn) == [true, false])
        #expect(f.folders.active().map(\.name) == ["dearly"])

        try f.folders.add(nexus, home: f.home)
        #expect(f.folders.all().map(\.isOn) == [true, true])

        f.folders.remove(dearly.path)
        #expect(f.folders.all().map(\.name) == ["nexus"])

        // A listed folder that no longer passes the check can still be turned back on; its state says why.
        f.folders.turnOff(nexus.path)
        try FileManager.default.removeItem(at: nexus.appendingPathComponent(".git"))
        try f.folders.add(nexus, home: f.home)
        #expect(f.folders.active().map(\.name) == ["nexus"])
    }

    // Lists saved before folders could be off carry over, every folder on.
    @Test func aListSavedBeforeFoldersCouldBeOffCarriesOverWithEveryFolderOn() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        try writePrivate(Data(#"[{"path":"\#(nexus.path)","addedAt":1}]"#.utf8), to: f.folders.file)
        #expect(f.folders.all() == [RCFolder(path: nexus.path, addedAt: 1, isOn: true)])
    }

    @Test func aCommandNamesAFolderByPathOrAListedFolderByName() throws {
        let f = try KeeperFixture()
        let dearly = try f.repo("dearly")
        #expect(Paths.canonical(RCFolderQuery.resolve("~/code/dearly", workingDirectory: f.root, home: f.home)) == dearly.path)
        #expect(Paths.canonical(RCFolderQuery.resolve("./code/dearly", workingDirectory: f.home, home: f.home)) == dearly.path)
        #expect(Paths.canonical(RCFolderQuery.resolve(dearly.path, workingDirectory: f.root, home: f.home)) == dearly.path)
        // A bare name is not looked for under any fixed folder.
        #expect(Paths.canonical(RCFolderQuery.resolve("dearly", workingDirectory: f.home, home: f.home)) != dearly.path)
        let listed = [RCFolder(path: dearly.path, addedAt: 1)]
        #expect(RCFolderQuery.onList("dearly", listed, workingDirectory: f.home, home: f.home)?.path == dearly.path)
    }
}

@Suite("RC servers", .serialized)
struct RemoteControlServerTests {

    // Acceptance 2: turning nexus on starts its server at once, on the CLI's account, with the claude-rc options.
    @Test func turningAFolderOnStartsItsServerWithTheClaudeRCOptions() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        let supervisor = f.supervisor()
        let now = Date()

        try supervisor.turnOn(nexus, now: now)

        let spec = try #require(f.processes.launched.first)
        #expect(spec.arguments == ["claude", "remote-control", "--spawn", "worktree", "--no-create-session-in-dir",
                                   "--permission-mode", "auto", "--remote-control-session-name-prefix", "nexus"])
        #expect(spec.directory.path == nexus.path)
        #expect(spec.environment[ProcessEntry.serverMarker] == nexus.path)
        #expect(supervisor.views().first?.state == .starting)
        #expect(supervisor.views().first?.account == f.cliAccount)

        #expect(supervisor.tick(now: now.addingTimeInterval(21)).first?.state == .running)
        #expect(f.processes.launchCount == 1)
    }

    @Test func aServerThatPrintsReadyCountsAsRunningAtOnce() throws {
        let f = try KeeperFixture()
        let supervisor = f.supervisor()
        try supervisor.turnOn(try f.repo("nexus"))
        f.processes.write(output: "Remote Control\nReady\n", to: f.processes.launched[0])
        #expect(supervisor.tick().first?.state == .running)
    }

    // Acceptance 3 (the server part): a server that ended comes back 10 seconds later.
    @Test func aStoppedServerStartsAgainAfterTenSecondsThenBacksOffToFiveMinutesAndResetsAfterAHealthyRun() throws {
        let f = try KeeperFixture()
        let supervisor = f.supervisor()
        var now = Date()
        try supervisor.turnOn(try f.repo("nexus"), now: now)

        var waits: [TimeInterval] = []
        for _ in 0..<7 {
            now = now.addingTimeInterval(5)
            f.processes.end(f.servers()[0].pid, output: "Remote Control disconnected.")
            let view = supervisor.tick(now: now).first!
            guard case .restarting(let at) = view.state else { Issue.record("not restarting: \(view.state)"); return }
            waits.append(at.timeIntervalSince(now))
            #expect(supervisor.tick(now: at.addingTimeInterval(-1)).first?.state == .restarting(at: at))
            now = at
            supervisor.tick(now: now)
            #expect(f.servers().count == 1)
        }
        #expect(waits == [10, 20, 40, 80, 160, 300, 300])

        now = now.addingTimeInterval(121)
        f.processes.end(f.servers()[0].pid)
        guard case .restarting(let at) = supervisor.tick(now: now).first!.state else { Issue.record("not restarting"); return }
        #expect(at.timeIntervalSince(now) == 10)
    }

    // Acceptance 8 and 19: Claude Code's trust question is never answered and the server is not started over and
    // over; once the person accepted it in a terminal, the next check starts it.
    @Test func anUntrustedFolderWaitsForThePersonAndStartsOnceTrusted() throws {
        let f = try KeeperFixture()
        let dearly = try f.repo("dearly")
        try f.trust(dearly.path, false)
        let supervisor = f.supervisor()
        var now = Date()
        try supervisor.turnOn(dearly, now: now)
        f.processes.end(f.servers()[0].pid, output: "Error: Workspace not trusted. Please run `claude` in \(dearly.path) first to review and accept the workspace trust dialog.\n")

        for _ in 0..<5 {
            now = now.addingTimeInterval(600)
            let view = supervisor.tick(now: now).first!
            #expect(view.state == .needsTrust)
            #expect(view.state.needsPerson)
            #expect(view.state.hint == "터미널에서 한 번 승인하면 시작됩니다")
        }
        #expect(f.processes.launchCount == 1)

        try f.trust(dearly.path)
        #expect(supervisor.tick(now: now.addingTimeInterval(10)).first?.state == .starting)
        #expect(f.processes.launchCount == 2)
    }

    @Test func aFolderUnderATrustedFolderCountsAsTrusted() throws {
        let f = try KeeperFixture()
        try f.trust(f.code.path)
        let answers = ClaudeCodeAnswers(globalConfig: f.globalConfig, home: f.home)
        #expect(answers.isTrusted(f.code.appendingPathComponent("dearly").path))
        try f.trust(f.home.path)
        try f.trust(f.code.path, false)
        #expect(!answers.isTrusted(f.code.appendingPathComponent("dearly").path))
    }

    @Test func theRemoteControlQuestionAndAMissingLoginWaitForThePersonToo() throws {
        let f = try KeeperFixture()
        let supervisor = f.supervisor()
        var now = Date()
        try f.writeConfig([:])
        try f.trust(try f.repo("nexus").path)
        try supervisor.turnOn(f.code.appendingPathComponent("nexus"), now: now)
        f.processes.end(f.servers()[0].pid, output: "Enable Remote Control? (y/n) \nRemote Control did not start: \"Enable Remote Control?\" got no answer.")
        now = now.addingTimeInterval(400)
        #expect(supervisor.tick(now: now).first?.state == .needsRemoteControl)
        #expect(f.processes.launchCount == 1)

        var config = f.config(); config["remoteDialogSeen"] = true
        try f.writeConfig(config)
        supervisor.tick(now: now)
        #expect(f.processes.launchCount == 2)

        f.processes.end(f.servers()[0].pid, output: "Error: You must be logged in to use Remote Control.\n")
        now = now.addingTimeInterval(400)
        #expect(supervisor.tick(now: now).first?.state == .needsLogin)
        #expect(f.processes.launchCount == 2)
        config = f.config(); config["oauthAccount"] = ["accountUuid": ClaudeFixture.b, "organizationUuid": ClaudeFixture.org]
        try f.writeConfig(config)
        supervisor.tick(now: now)
        #expect(f.processes.launchCount == 3)
    }

    // Acceptance 7: a `claude rc` started by hand in the folder is left alone and nothing is started there.
    @Test func aServerStartedByHandMakesTheFolderServedElsewhereAndRotaStartsNothing() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        let hand = f.processes.add(arguments: ["claude", "rc"], cwd: nexus.path)
        let supervisor = f.supervisor()
        var now = Date()

        try supervisor.turnOn(nexus, now: now)
        for _ in 0..<10 {
            now = now.addingTimeInterval(60)
            #expect(supervisor.tick(now: now).first?.state == .servedElsewhere)
        }
        #expect(f.processes.launchCount == 0)
        supervisor.turnOff(nexus.path, now: now)
        #expect(f.processes.signals.isEmpty)
        #expect(f.processes.entry(hand.pid) != nil)

        try supervisor.turnOn(nexus, now: now)
        f.processes.end(hand.pid)
        supervisor.tick(now: now.addingTimeInterval(10))
        #expect(f.processes.launchCount == 1)
    }

    @Test func claudeCodesOwnAlreadyServedMessageWaitsTheLongestBeforeTryingAgain() throws {
        let f = try KeeperFixture()
        let supervisor = f.supervisor()
        let now = Date()
        try supervisor.turnOn(try f.repo("nexus"), now: now)
        f.processes.end(f.servers()[0].pid, output: "This folder is already served by another Claude Code on this device. Stop it first.")
        #expect(supervisor.tick(now: now.addingTimeInterval(1)).first?.state == .servedElsewhere)
        supervisor.tick(now: now.addingTimeInterval(200))
        #expect(f.processes.launchCount == 1)
        supervisor.tick(now: now.addingTimeInterval(302))
        #expect(f.processes.launchCount == 2)
    }

    // Acceptance 6: a restarted rota takes its server back and never starts a second one for the folder.
    @Test func aRestartedRotaTakesItsServersBackInsteadOfStartingSecondOnes() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        let now = Date()
        try f.supervisor().turnOn(nexus, now: now)

        let again = f.supervisor()
        #expect(again.tick(now: now.addingTimeInterval(30)).first?.state == .running)
        #expect(f.processes.launchCount == 1)
    }

    @Test func aServerItsRecordsLostIsTakenBackAndADuplicateIsStopped() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        try f.folders.add(nexus, home: f.home)
        let args = RCServerOptions.arguments(name: "nexus")
        let older = f.processes.add(arguments: args, cwd: nexus.path, markers: [ProcessEntry.serverMarker: nexus.path])
        let newer = f.processes.add(arguments: args, cwd: nexus.path, markers: [ProcessEntry.serverMarker: nexus.path])

        let supervisor = f.supervisor()
        supervisor.tick()

        #expect(supervisor.serverPids() == [older.pid])
        #expect(f.processes.signals.map(\.pid) == [newer.pid])
        #expect(f.processes.launchCount == 0)
    }

    @Test func turningAFolderOffAsksItsServerToStopThenInsists() throws {
        let f = try KeeperFixture()
        f.processes.signalsEnd = [SIGKILL]
        let nexus = try f.repo("nexus")
        let supervisor = f.supervisor()
        let now = Date()
        try supervisor.turnOn(nexus, now: now)

        supervisor.turnOff(nexus.path, now: now)
        supervisor.tick(now: now.addingTimeInterval(11))
        supervisor.tick(now: now.addingTimeInterval(31))
        #expect(f.processes.signals.map(\.signal) == [SIGINT, SIGTERM, SIGKILL])
        supervisor.tick(now: now.addingTimeInterval(32))
        #expect(supervisor.views().map(\.state) == [.off])
        #expect(supervisor.serverPids().isEmpty)
        #expect(f.processes.launchCount == 1)
        // Off stays off: no server is started for it later.
        supervisor.tick(now: now.addingTimeInterval(120))
        #expect(f.processes.launchCount == 1)
    }

    @Test func removingAFolderStopsItsServerAndTakesItOffTheList() throws {
        let f = try KeeperFixture()
        f.processes.signalsEnd = [SIGINT]
        let nexus = try f.repo("nexus")
        let supervisor = f.supervisor()
        let now = Date()
        try supervisor.turnOn(nexus, now: now)

        supervisor.remove(nexus.path, now: now)
        supervisor.tick(now: now.addingTimeInterval(1))
        #expect(f.processes.signals.map(\.signal) == [SIGINT])
        #expect(supervisor.views().isEmpty)
        #expect(f.folders.all().isEmpty)
        #expect(supervisor.serverPids().isEmpty)
        supervisor.tick(now: now.addingTimeInterval(120))
        #expect(f.processes.launchCount == 1)
    }

    // Acceptance 9 and 15 (the server part): after a switch moved the CLI, each server starts again on the new account.
    @Test func restartingAllStopsEachServerAndStartsItAgainOnTheNewAccount() throws {
        let f = try KeeperFixture()
        let supervisor = f.supervisor()
        let now = Date()
        try supervisor.turnOn(try f.repo("nexus"), now: now)
        try supervisor.turnOn(try f.repo("dearly"), now: now)

        f.cliAccount = ClaudeFixture.b
        supervisor.restartAll(now: now)
        #expect(supervisor.isRestarting)
        supervisor.tick(now: now.addingTimeInterval(1))

        #expect(!supervisor.isRestarting)
        #expect(f.processes.signals.map(\.signal) == [SIGINT, SIGINT])
        #expect(f.processes.launchCount == 4)
        #expect(supervisor.views().allSatisfy { $0.account == ClaudeFixture.b })
    }

    @Test func aFolderThatStoppedBeingARepositoryIsShownSoAndNotStarted() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        let supervisor = f.supervisor()
        try supervisor.turnOn(nexus)
        f.processes.end(f.servers()[0].pid)
        try FileManager.default.removeItem(at: nexus.appendingPathComponent(".git"))
        #expect(supervisor.tick(now: Date().addingTimeInterval(60)).first?.state == .notRepository)
        #expect(f.processes.launchCount == 1)
    }

    @Test func theNetworkComingBackRetriesAWaitingServerAtOnce() throws {
        let f = try KeeperFixture()
        let supervisor = f.supervisor()
        let now = Date()
        try supervisor.turnOn(try f.repo("nexus"), now: now)
        f.processes.end(f.servers()[0].pid)
        supervisor.tick(now: now.addingTimeInterval(1))
        supervisor.retryNow(now: now.addingTimeInterval(2))
        #expect(f.processes.launchCount == 2)
    }

    @Test func serverStatesReadAsTheSpecNamesThem() {
        let at = Date(timeIntervalSince1970: 0)
        let utc = TimeZone(identifier: "UTC")!
        #expect(RCServerState.running.text() == "실행 중")
        #expect(RCServerState.starting.text() == "시작 중")
        #expect(RCServerState.restarting(at: at).text(timeZone: utc) == "다시 띄우는 중 · 00:00:00")
        #expect(RCServerState.needsTrust.text() == "확인 필요")
        #expect(RCServerState.needsRemoteControl.text() == "Remote Control 허용 필요")
        #expect(RCServerState.needsLogin.text() == "로그인 필요")
        #expect(RCServerState.servedElsewhere.text() == "다른 곳에서 실행 중")
        #expect(RCServerState.notRepository.text() == "git 저장소 아님")
    }

    @Test func onlyAClaudeRemoteControlServerCountsAsOne() {
        #expect(ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["claude", "rc"]).isRemoteControlServer)
        #expect(ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["/Users/x/.local/share/claude/versions/2.1.335", "remote-control", "--spawn", "worktree"]).isRemoteControlServer)
        #expect(!ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["claude", "--remote-control"]).isRemoteControlServer)
        #expect(!ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["claude", "--resume", "x"]).isRemoteControlServer)
        #expect(!ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["vim", "rc"]).isRemoteControlServer)
    }
}

/// The real launcher and process table, with a compiled stand-in for `claude` in temporary folders. No real
/// Claude Code runs, and the only processes signalled are the ones these tests start.
@Suite("RC servers with real processes", .serialized)
struct RemoteControlLiveProcessTests {

    private func liveFixture() throws -> (KeeperFixture, URL) {
        let f = try KeeperFixture()
        return (f, try FakeClaudeBinary.path())
    }

    private func liveSupervisor(_ f: KeeperFixture, claude: URL) -> RCSupervisor {
        var timing = f.timing
        timing.initialDelay = 0.2; timing.readyAfter = 0.5
        return f.supervisor(table: FixtureProcessTable(home: Paths.canonical(f.home)), launcher: LiveProcessLauncher(), claude: claude, timing: timing)
    }

    private func cleanUp(_ pids: [Int32]) { pids.forEach { kill($0, SIGKILL) } }

    @Test func aServerStartsDetachedInItsFolderWithNoTerminalAndOnlyItsOwnDescriptors() throws {
        let (f, claude) = try liveFixture()
        let nexus = try f.repo("nexus")
        let supervisor = liveSupervisor(f, claude: claude)
        try supervisor.turnOn(nexus)
        let pid = try #require(supervisor.serverPids().first)
        defer { cleanUp([pid]) }

        let log = supervisor.logFile(nexus.path)
        #expect(eventually { supervisor.logTail(nexus.path).contains("Ready") })
        let output = supervisor.logTail(nexus.path)
        #expect(output.contains("[claude] [remote-control] [--spawn] [worktree] [--no-create-session-in-dir] [--permission-mode] [auto]"))
        #expect(output.contains("tty: 0 0"))
        // stdin, stdout, stderr, and the folder listing itself: nothing of the test runner's leaks in.
        #expect(output.contains("fds: 0 1 2 3\n"))
        #expect(getsid(pid) == pid)
        let entry = try #require(LiveProcessTable().entry(pid))
        #expect(entry.cwd == nexus.path)
        #expect(entry.markers[ProcessEntry.serverMarker] == nexus.path)
        #expect(entry.isRemoteControlServer)
        #expect(FileManager.default.fileExists(atPath: log.path))
        #expect(eventually { supervisor.tick().first?.state == .running })
    }

    // Acceptance 3 and 6 with real processes: a killed server comes back, and a second rota adopts it instead of
    // starting another.
    @Test func aKilledServerComesBackAndASecondRotaTakesItOver() throws {
        let (f, claude) = try liveFixture()
        let nexus = try f.repo("nexus")
        let first = liveSupervisor(f, claude: claude)
        try first.turnOn(nexus)
        let original = try #require(first.serverPids().first)
        kill(original, SIGKILL)
        #expect(eventually { first.tick(); return (first.serverPids().first ?? original) != original })
        let replacement = try #require(first.serverPids().first)
        defer { cleanUp([original, replacement]) }

        let second = liveSupervisor(f, claude: claude)
        for _ in 0..<5 { second.tick(); usleep(100_000) }
        #expect(second.serverPids() == [replacement])
        let running = LiveProcessTable().snapshot().filter { $0.markers[ProcessEntry.serverMarker] == nexus.path && $0.isRemoteControlServer }
        #expect(running.map(\.pid) == [replacement])
    }

    @Test func turningOffStopsTheServerWithAnInterrupt() throws {
        let (f, claude) = try liveFixture()
        let nexus = try f.repo("nexus")
        let supervisor = liveSupervisor(f, claude: claude)
        try supervisor.turnOn(nexus)
        let pid = try #require(supervisor.serverPids().first)
        defer { cleanUp([pid]) }
        #expect(eventually { supervisor.logTail(nexus.path).contains("Ready") })

        supervisor.turnOff(nexus.path)
        #expect(eventually { supervisor.tick(); return supervisor.serverPids().isEmpty })
        #expect(supervisor.logTail(nexus.path).contains("stopped by signal 2"))
    }

    @Test func anUntrustedFolderEndsWithClaudeCodesMessageAndIsNotStartedAgain() throws {
        let (f, claude) = try liveFixture()
        let dearly = try f.repo("dearly")
        try Data("untrusted".utf8).write(to: dearly.appendingPathComponent(".fake-claude"))
        try f.trust(dearly.path, false)
        let supervisor = liveSupervisor(f, claude: claude)
        try supervisor.turnOn(dearly)
        #expect(eventually { supervisor.tick().first?.state == .needsTrust })
        for _ in 0..<5 { supervisor.tick(); usleep(100_000) }
        #expect(supervisor.serverPids().isEmpty)
        #expect(supervisor.views().first?.state == .needsTrust)
    }

    // Acceptance 7 with a real process: a hand-started `claude rc` is seen, never signalled, and nothing is started.
    @Test func aHandStartedServerIsLeftAloneAndTheLauncherRefusesToSignalIt() throws {
        let (f, claude) = try liveFixture()
        let nexus = try f.repo("nexus")
        let hand = Process()
        hand.executableURL = claude
        hand.arguments = ["rc"]
        hand.currentDirectoryURL = nexus
        hand.standardOutput = FileHandle.nullDevice
        try hand.run()
        defer { hand.terminate() }
        #expect(eventually { LiveProcessTable().entry(hand.processIdentifier)?.cwd == nexus.path })

        let supervisor = liveSupervisor(f, claude: claude)
        try supervisor.turnOn(nexus)
        #expect(supervisor.views().first?.state == .servedElsewhere)
        #expect(supervisor.serverPids().isEmpty)
        let start = try #require(LiveProcessTable().entry(hand.processIdentifier)).startTime
        #expect(!LiveProcessLauncher().signal(hand.processIdentifier, startTime: start, SIGTERM))
        supervisor.turnOff(nexus.path)
        #expect(hand.isRunning)
    }
}

/// Cases the code review raised, each reproduced before its repair.
@Suite("RC servers: review repairs", .serialized)
struct RemoteControlReviewRepairTests {

    // A server someone starts from inside one of rota's sessions inherits rota's marker but is not rota's.
    @Test func aServerStartedFromInsideARotaSessionIsNeitherAdoptedNorSignalled() throws {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus"), dearly = try f.repo("dearly")
        let supervisor = f.supervisor()
        try supervisor.turnOn(nexus)
        try supervisor.turnOn(dearly)
        f.processes.end(f.servers().first { $0.cwd == dearly.path }!.pid)
        let inherited = f.processes.add(arguments: ["claude", "remote-control"], cwd: dearly.path,
                                        markers: [ProcessEntry.serverMarker: nexus.path])
        let launched = f.processes.launchCount

        let views = supervisor.tick(now: Date().addingTimeInterval(60))

        #expect(!f.processes.signals.contains { $0.pid == inherited.pid })
        #expect(!supervisor.serverPids().contains(inherited.pid))
        #expect(views.first { $0.folder.path == dearly.path }?.state == .servedElsewhere)
        #expect(f.processes.launchCount == launched)
    }

    @Test func aQuestionAskedAgainAfterALookingAnswerWaitsTheLongestBeforeTheNextTry() throws {
        let f = try KeeperFixture()
        let supervisor = f.supervisor()
        var now = Date()
        try supervisor.turnOn(try f.repo("nexus"), now: now)
        // The config says signed in, but the token behind it no longer works.
        for _ in 0..<2 {
            f.processes.end(f.servers()[0].pid, output: "Error: You must be logged in to use Remote Control.\n")
            now = now.addingTimeInterval(10)
            supervisor.tick(now: now)
        }
        #expect(f.processes.launchCount == 2)
        #expect(f.servers().isEmpty)
        for _ in 0..<20 { now = now.addingTimeInterval(10); supervisor.tick(now: now) }
        #expect(f.processes.launchCount == 2)
        supervisor.tick(now: now.addingTimeInterval(300))
        #expect(f.processes.launchCount == 3)
    }

    @Test func aServerThatCannotBeSignalledDoesNotHoldARestartForGood() throws {
        let f = try KeeperFixture()
        f.processes.signalsEnd = []
        let supervisor = f.supervisor()
        let now = Date()
        try supervisor.turnOn(try f.repo("nexus"), now: now)
        supervisor.restartAll(now: now)
        supervisor.tick(now: now.addingTimeInterval(31))
        #expect(supervisor.isRestarting)
        supervisor.tick(now: now.addingTimeInterval(61))
        #expect(!supervisor.isRestarting)
    }

    @Test func serversStartedThroughALauncherOrWithOptionsFirstAreSeen() {
        #expect(ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["/opt/homebrew/bin/node", "/opt/homebrew/bin/claude", "remote-control"]).isRemoteControlServer)
        #expect(ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["claude", "--permission-mode", "auto", "remote-control"]).isRemoteControlServer)
        #expect(!ProcessEntry(pid: 1, ppid: 1, startTime: 1, arguments: ["/opt/homebrew/bin/node", "server.js", "rc"]).isRemoteControlServer)
    }

    @Test func reapingCollectsOnlyRotasOwnChildren() throws {
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sh")
        other.arguments = ["-c", "exit 3"]
        try other.run()
        usleep(200_000)
        LiveProcessLauncher().reap([999_999])
        other.waitUntilExit()
        #expect(other.terminationStatus == 3)
    }

    @Test func theLoginShellsPathIsReadEvenWhenItsRcFilesLeaveAProgramRunningAndPrintNoise() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rota-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let shell = dir.appendingPathComponent("fake-zsh")
        // An agent left running in the background with the shell's output, and a greeting with a slash in it.
        try Data("#!/bin/sh\nsleep 30 &\necho 'welcome to /dev/null land'\nPATH=/opt/tools/bin:/usr/bin\nexport PATH\neval \"$2\"\n".utf8).write(to: shell)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shell.path)
        let started = Date()
        #expect(LaunchEnvironment.loginShellPath(shell: shell.path) == "/opt/tools/bin:/usr/bin")
        #expect(Date().timeIntervalSince(started) < 4)
    }

    // A menu bar app opened by an agent inside a Claude session starts its servers as if opened from Finder.
    @Test func whatRotaStartsGetsNothingOfTheSessionRotaWasOpenedFrom() {
        let env = LaunchEnvironment.make(
            base: ["CLAUDE_CODE_REMOTE": "true", "CLAUDE_CODE_IGNORE_PERSISTED_TRUST": "1", "CLAUDECODE": "1",
                   "ANTHROPIC_BASE_URL": "http://x", "ROTA_HOME": "/tmp/x", "LANG": "ko_KR.UTF-8", "PATH": "/usr/bin"],
            loginPath: nil, home: URL(fileURLWithPath: "/Users/me"))

        #expect(Set(env.keys) == ["LANG", "PATH", "HOME"])
    }
}
