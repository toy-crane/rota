import Foundation
import Testing
@testable import RotaCore

/// `rota rc on <folder> --trust` (docs/specs/rota-agent-skill/spec.md): the folder's trust goes into Claude Code's config
/// under Claude Code's own lock, and nothing else in that file changes.
@Suite("Folder trust", .serialized)
struct FolderTrustTests {

    /// A config the way Claude Code keeps it: other settings, another project with its own keys, and the untrusted folder.
    private func untrustedRepo(_ f: KeeperFixture) throws -> URL {
        let dearly = try f.repo("dearly")
        var config = f.config()
        config["numStartups"] = 41
        config["projects"] = [
            dearly.path: ["hasTrustDialogAccepted": false, "allowedTools": ["Bash"]],
            "/elsewhere/api": ["hasTrustDialogAccepted": true, "lastCost": 1.5],
        ]
        try f.writeConfig(config)
        return dearly
    }

    private func bytes(_ f: KeeperFixture) throws -> Data { try Data(contentsOf: f.globalConfig) }
    private var configLock: (KeeperFixture) -> URL { { $0.home.appendingPathComponent(".claude.json.lock") } }

    // Acceptance 3 (the file's part): only the folder's trust changes; the server starts without asking.
    @Test func trustWritesOnlyThatFoldersTrustAndStartsTheServer() throws {
        let f = try KeeperFixture()
        let dearly = try untrustedRepo(f)
        var expected = f.config()
        var projects = expected["projects"] as! [String: Any]
        projects[dearly.path] = ["hasTrustDialogAccepted": true, "allowedTools": ["Bash"]]
        expected["projects"] = projects

        let (_, trust) = try f.supervisor().turnOn(dearly, trusting: 1)

        #expect(trust == .written)
        #expect(NSDictionary(dictionary: f.config()) == NSDictionary(dictionary: expected))
        #expect(f.processes.launchCount == 1)
        #expect(!FileManager.default.fileExists(atPath: configLock(f).path))
    }

    // The app writes the trust off the main thread and turns the folder on afterwards, so this step leaves the list alone.
    @Test func trustAloneLeavesTheListAndServersAlone() throws {
        let f = try KeeperFixture()
        let dearly = try untrustedRepo(f)
        let supervisor = f.supervisor()

        let trust = try supervisor.trust(dearly, lockTimeout: 1)

        #expect(trust == .written)
        #expect(supervisor.folders.all().isEmpty)
        #expect(f.processes.launchCount == 0)
    }

    @Test func anAlreadyTrustedFolderIsLeftUnwritten() throws {
        let f = try KeeperFixture()
        let dearly = try f.repo("dearly")
        let before = try bytes(f)

        let (_, trust) = try f.supervisor().turnOn(dearly, trusting: 1)

        #expect(trust == .already)
        #expect(try bytes(f) == before)
    }

    // Acceptance 4: without --trust nothing is written and the folder waits for the person, as before.
    @Test func turningOnWithoutTrustWritesNothing() throws {
        let f = try KeeperFixture()
        let dearly = try untrustedRepo(f)
        let before = try bytes(f)

        try f.supervisor().turnOn(dearly)

        #expect(try bytes(f) == before)
        #expect(ClaudeCodeAnswers(globalConfig: f.globalConfig, home: f.home).isTrusted(dearly.path) == false)
    }

    // Acceptance 5: Claude Code holding its lock makes --trust give up; the file and the folder list stay as they were.
    @Test func aHeldConfigLockLeavesTheFileAndTheListAlone() throws {
        let f = try KeeperFixture()
        let dearly = try untrustedRepo(f)
        let before = try bytes(f)
        try FileManager.default.createDirectory(at: configLock(f), withIntermediateDirectories: false)
        let supervisor = f.supervisor()

        #expect(throws: RCFolderError.trust(.locked)) { try supervisor.turnOn(dearly, trusting: 0.3) }

        #expect(try bytes(f) == before)
        #expect(supervisor.folders.all().isEmpty)
        #expect(f.processes.launchCount == 0)
        #expect(FileManager.default.fileExists(atPath: configLock(f).path)) // Claude Code's lock is not taken over
    }

    // Acceptance 5: a writer that keeps changing the file under the same lock, as Claude Code does, loses nothing.
    @Test func aWriterUnderTheSameLockKeepsItsValuesAndTheTrust() async throws {
        let f = try KeeperFixture()
        let dearly = try untrustedRepo(f)
        let lock = configLock(f), file = f.globalConfig
        let rounds = 60

        // Each round the writer finds the value it wrote last; a write that ignored the lock would bring back an older one.
        let writer = Task.detached {
            for i in 1...rounds {
                guard let held = DirectoryLock.acquire(lock, stale: 10, timeout: 5) else { return false }
                var config = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
                guard config["numStartups"] as? Int == (i == 1 ? 41 : i - 1) else { held.release(); return false }
                config["numStartups"] = i
                try? JSONSerialization.data(withJSONObject: config).write(to: file, options: .atomic)
                held.release()
                usleep(2_000)
            }
            return true
        }
        usleep(20_000)
        let (_, trust) = try f.supervisor().turnOn(dearly, trusting: 5)
        #expect(await writer.value)

        #expect(trust == .written)
        #expect(f.config()["numStartups"] as? Int == rounds)
        #expect(ClaudeCodeAnswers(globalConfig: f.globalConfig, home: f.home).isTrusted(dearly.path))
    }

    @Test func aConfigThatIsNotJSONIsNotTouched() throws {
        let f = try KeeperFixture()
        let dearly = try f.repo("dearly")
        try Data("{ not json".utf8).write(to: f.globalConfig)
        let supervisor = f.supervisor()

        #expect(throws: RCFolderError.trust(.unreadable)) { try supervisor.turnOn(dearly, trusting: 1) }

        #expect(try bytes(f) == Data("{ not json".utf8))
        #expect(supervisor.folders.all().isEmpty)
    }

    // The home folder and folders that are not repositories get no trust: Claude Code never saves trust for home.
    @Test func noTrustIsWrittenForAFolderThatIsNotARepository() throws {
        let f = try KeeperFixture()
        try FileManager.default.createDirectory(at: f.home.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let notes = try f.folder("notes")
        let before = try bytes(f)
        let supervisor = f.supervisor()

        #expect(throws: RCFolderError.notRepository(f.home.path)) { try supervisor.turnOn(f.home, trusting: 1) }
        #expect(throws: RCFolderError.notRepository(notes.path)) { try supervisor.turnOn(notes, trusting: 1) }

        #expect(try bytes(f) == before)
    }
}
