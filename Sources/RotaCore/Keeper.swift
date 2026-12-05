import Darwin
import Foundation

/// What rota-keeper does around every switch, automatic or not (docs/decisions/remote-control-servers.md):
/// once the CLI has moved to the new account, rota's servers start again on it and the conversations they were
/// running are reopened there. When the CLI did not move, nothing changes.
public final class Keeper: @unchecked Sendable {
    public let supervisor: RCSupervisor
    public let carry: CarryOver
    public let store: KeeperStore

    public struct Timing: Sendable {
        public var poll: Duration = .milliseconds(500)
        /// A conversation's process still running this long after its server was asked to stop gets SIGTERM…
        public var leftoverGrace: TimeInterval = 10
        /// …then SIGKILL.
        public var leftoverKill: TimeInterval = 25
        /// Past this, rota reopens what has ended and gives up waiting on the rest.
        public var giveUp: TimeInterval = 45
        public init() {}
    }
    let timing: Timing

    public init(supervisor: RCSupervisor, carry: CarryOver, store: KeeperStore, timing: Timing = Timing()) {
        self.supervisor = supervisor; self.carry = carry; self.store = store; self.timing = timing
    }

    /// Taken as a switch begins: the conversations rota's servers (and earlier carries) are running at that moment.
    public struct SwitchPlan: Sendable {
        public let candidates: [CarryCandidate]
        /// Kept out of the Desktop handover: they are reopened as Remote Control sessions instead.
        public var sessionIds: Set<String> { Set(candidates.map(\.sessionId)) }
    }

    public func plan() -> SwitchPlan {
        SwitchPlan(candidates: carry.candidates(serverPids: supervisor.serverPids()))
    }

    /// After a switch. Returns how many conversations were reopened.
    @discardableResult
    public func follow(_ plan: SwitchPlan, cliMoved: Bool) async -> Int {
        guard cliMoved else { return 0 }
        supervisor.restartAll()
        carry.stopAll()
        let started = Date()
        while true {
            supervisor.tick()
            let leftovers = plan.candidates.filter(carry.isAlive)
            if leftovers.isEmpty && !supervisor.isRestarting { break }
            let waited = Date().timeIntervalSince(started)
            if waited >= timing.giveUp { break }
            if waited >= timing.leftoverKill { leftovers.forEach { carry.endLeftover($0, signal: SIGKILL) } }
            else if waited >= timing.leftoverGrace { leftovers.forEach { carry.endLeftover($0) } }
            try? await Task.sleep(for: timing.poll)
        }
        carry.tick()
        // Two programs writing one conversation can break it: only conversations whose process has ended reopen.
        return carry.reopen(plan.candidates.filter { !carry.isAlive($0) })
    }

    /// The periodic check of servers and carried conversations.
    @discardableResult
    public func tick(now: Date = Date()) -> [RCServerView] {
        carry.tick()
        return supervisor.tick(now: now)
    }
}
