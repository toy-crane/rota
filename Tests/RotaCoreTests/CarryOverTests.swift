import Darwin
import Foundation
import Testing
@testable import RotaCore

private let s1 = "11111111-1111-4111-8111-111111111111"
private let s2 = "22222222-2222-4222-8222-222222222222"
private let s3 = "33333333-3333-4333-8333-333333333333"

@Suite("Carrying conversations over a switch", .serialized)
struct CarryOverTests {

    /// nexus on with rota's server running two sessions; a hand-started server elsewhere runs a third.
    private func serving() throws -> (KeeperFixture, Keeper, URL, URL) {
        let f = try KeeperFixture()
        let nexus = try f.repo("nexus")
        let keeper = f.keeper()
        try keeper.supervisor.turnOn(nexus)
        let server = f.servers()[0]
        let tree1 = try f.worktree(nexus, 1), tree2 = try f.worktree(nexus, 2)
        let marker = [ProcessEntry.serverMarker: nexus.path]
        let one = f.processes.add(arguments: ["claude", "--sdk-url", "x"], cwd: tree1.path, ppid: server.pid, markers: marker)
        let two = f.processes.add(arguments: ["claude", "--sdk-url", "y"], cwd: tree2.path, ppid: server.pid)
        try f.register(pid: one.pid, sessionId: s1, cwd: tree1.path, name: "Plan the memory layout")
        try f.register(pid: two.pid, sessionId: s2, cwd: tree2.path, name: "Fix the sync")

        let dearly = try f.repo("dearly")
        let hand = f.processes.add(arguments: ["claude", "rc"], cwd: dearly.path)
        let third = f.processes.add(arguments: ["claude", "--sdk-url", "z"], cwd: dearly.path, ppid: hand.pid)
        try f.register(pid: third.pid, sessionId: s3, cwd: dearly.path, name: "Not ours")
        return (f, keeper, tree1, tree2)
    }

    @Test func theConversationsRotasServersRunAreTheOnesCarried() throws {
        let (f, keeper, tree1, tree2) = try serving()
        defer { withExtendedLifetime(f) {} }
        let plan = keeper.plan()
        #expect(plan.candidates.map(\.sessionId) == [s1, s2])
        #expect(plan.candidates.map(\.folder) == [tree1.path, tree2.path])
        #expect(plan.candidates.map(\.title) == ["Plan the memory layout", "Fix the sync"])
        #expect(plan.sessionIds == [s1, s2])
    }

    // Acceptance 9, 10 and 15 (rota's part): after the CLI moved, servers start again on the new account and each
    // conversation is reopened in its own folder, title kept, with Remote Control, and nothing sent to it.
    @Test func afterTheCLIMovedServersRestartAndEachConversationIsReopenedInItsFolder() async throws {
        let (f, keeper, tree1, _) = try serving()
        let plan = keeper.plan()
        f.cliAccount = ClaudeFixture.b

        let carried = await keeper.follow(plan, cliMoved: true)

        #expect(carried == 2)
        let servers = f.servers()
        #expect(servers.count == 1)
        #expect(keeper.supervisor.views().first?.account == ClaudeFixture.b)
        let reopen = try #require(f.processes.launched.first { $0.arguments.contains("--resume") && $0.arguments.contains(s1) })
        #expect(reopen.arguments == ["rota", "--rc-carry", "/fake/bin/claude", "--resume", s1, "--permission-mode", "auto",
                                     "--remote-control", "Plan the memory layout"])
        #expect(reopen.directory.path == tree1.path)
        #expect(reopen.environment[ProcessEntry.carryMarker] == s1)
        #expect(keeper.carry.sessions().map(\.sessionId).sorted() == [s1, s2])
        #expect(keeper.carry.sessions().allSatisfy { $0.account == ClaudeFixture.b })
        // The hand-started server and its session were never touched.
        #expect(f.processes.snapshot().contains { $0.arguments == ["claude", "rc"] })
        #expect(f.processes.snapshot().contains { $0.arguments == ["claude", "--sdk-url", "z"] })
    }

    // Spec, after a switch 6: when the CLI did not move, servers stay and nothing is reopened.
    @Test func whenTheCLIDidNotMoveNothingChanges() async throws {
        let (f, keeper, _, _) = try serving()
        let launched = f.processes.launchCount
        #expect(await keeper.follow(keeper.plan(), cliMoved: false) == 0)
        #expect(f.processes.launchCount == launched)
        #expect(f.processes.signals.isEmpty)
    }

    // Spec, after a switch 5: a reopened conversation is carried again at the next switch; one that ended on its
    // own is not reopened.
    @Test func aReopenedConversationIsCarriedAgainAndOneThatEndedIsNot() async throws {
        let (f, keeper, _, _) = try serving()
        await keeper.follow(keeper.plan(), cliMoved: true)
        let holders = keeper.carry.sessions()
        // s2 ends on its own.
        let s2Holder = try #require(holders.first { $0.sessionId == s2 }?.pid)
        f.processes.end(s2Holder)
        keeper.tick()
        #expect(keeper.carry.sessions().map(\.sessionId) == [s1])

        let plan = keeper.plan()
        #expect(plan.sessionIds.contains(s1))
        #expect(!plan.sessionIds.contains(s2))
        f.cliAccount = ClaudeFixture.c
        let carried = await keeper.follow(plan, cliMoved: true)
        #expect(carried == plan.candidates.count)
        #expect(keeper.carry.sessions().map(\.sessionId) == [s1])
        #expect(keeper.carry.sessions().first?.account == ClaudeFixture.c)
    }

    // A `claude -p` a session runs is registered as `sdk-cli` too, but it is not a conversation to carry.
    @Test func aOneShotClaudeRunInsideASessionIsNotCarried() throws {
        let (f, keeper, tree1, _) = try serving()
        let session = try #require(f.processes.snapshot().first { $0.cwd == tree1.path })
        let oneShot = f.processes.add(arguments: ["claude", "-p", "x"], cwd: tree1.path, ppid: session.pid, markers: session.markers)
        try f.register(pid: oneShot.pid, sessionId: "44444444-4444-4444-8444-444444444444", cwd: tree1.path, name: nil, bridge: nil)
        #expect(keeper.plan().sessionIds == [s1, s2])
    }

    @Test func aConversationWhoseFolderIsGoneIsNotReopened() async throws {
        let (f, keeper, tree1, _) = try serving()
        let plan = keeper.plan()
        try FileManager.default.removeItem(at: tree1)
        #expect(await keeper.follow(plan, cliMoved: true) == 1)
        #expect(!f.processes.launched.contains { $0.arguments.contains(s1) && $0.arguments.contains("--resume") })
    }
}
