import Foundation
import Testing
@testable import RotaCore

/// The settings window's "명령줄 도구 설치" (docs/specs/rota-agent-skill/spec.md, 설치): the command and the skill,
/// both links into the app.
@Suite("Command line install")
struct InstallLinksTests {
    final class Fixture {
        let root: URL, home: URL, app: URL
        init() throws {
            root = URL(fileURLWithPath: Paths.canonical(FileManager.default.temporaryDirectory))
                .appendingPathComponent("rota-install-\(UUID().uuidString)")
            home = root.appendingPathComponent("home")
            app = root.appendingPathComponent("Applications/rota.app")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try makeApp(skill: "version 1")
        }
        deinit { try? FileManager.default.removeItem(at: root) }

        var executable: URL { app.appendingPathComponent("Contents/MacOS/RotaApp") }
        var skillFolder: URL { app.appendingPathComponent("Contents/Resources/skills/rota") }
        var commandLink: URL { home.appendingPathComponent(".local/bin/rota") }
        var skillLink: URL { home.appendingPathComponent(".claude/skills/rota") }

        /// The app as an update leaves it: the bundle replaced as a whole.
        func makeApp(skill: String) throws {
            try? FileManager.default.removeItem(at: app)
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: executable.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
            try FileManager.default.createDirectory(at: skillFolder, withIntermediateDirectories: true)
            try Data(skill.utf8).write(to: skillFolder.appendingPathComponent("SKILL.md"))
        }

        var install: CommandLineInstall {
            CommandLineInstall(links: [InstallLink(link: commandLink, target: executable, home: home),
                                       InstallLink(link: skillLink, target: skillFolder, home: home)])
        }

        func destination(_ link: URL) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) }
    }

    // Acceptance 1: both links point into the app, and an updated app's skill is what the link shows.
    @Test func installPointsTheCommandAndTheSkillIntoTheApp() throws {
        let f = try Fixture()
        #expect(f.install.isInstalled == false)

        #expect(f.install.install().isEmpty)

        #expect(f.install.isInstalled)
        #expect(f.destination(f.commandLink) == f.executable.path)
        #expect(f.destination(f.skillLink) == f.skillFolder.path)
        try f.makeApp(skill: "version 2")
        #expect(try String(contentsOf: f.skillLink.appendingPathComponent("SKILL.md"), encoding: .utf8) == "version 2")
        #expect(f.install.isInstalled)
    }

    // Acceptance 2: a skill folder rota did not make stays as it is, and the reason names it.
    @Test func aFolderInTheSkillsPlaceIsLeftAloneAndNamed() throws {
        let f = try Fixture()
        try FileManager.default.createDirectory(at: f.skillLink, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: f.skillLink.appendingPathComponent("SKILL.md"))

        let failures = f.install.install()

        #expect(failures.count == 1)
        #expect(failures.first?.contains("~/.claude/skills/rota") == true)
        #expect(try String(contentsOf: f.skillLink.appendingPathComponent("SKILL.md"), encoding: .utf8) == "mine")
        #expect(f.destination(f.skillLink) == nil)
        #expect(f.destination(f.commandLink) == f.executable.path)
        #expect(f.install.isInstalled == false)
    }

    // Acceptance 2: a Mac that has only the command from an earlier rota shows the button again and gets the skill.
    @Test func aMacWithOnlyTheCommandGetsTheSkill() throws {
        let f = try Fixture()
        try FileManager.default.createDirectory(at: f.commandLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: f.commandLink, withDestinationURL: f.executable)
        let before = try FileManager.default.attributesOfItem(atPath: f.commandLink.path)[.systemFileNumber] as? Int
        #expect(f.install.isInstalled == false)

        #expect(f.install.install().isEmpty)

        #expect(f.install.isInstalled)
        #expect(try FileManager.default.attributesOfItem(atPath: f.commandLink.path)[.systemFileNumber] as? Int == before)
        #expect(f.destination(f.skillLink) == f.skillFolder.path)
    }

    // Kept from the command's install: a link left pointing at an old app is replaced.
    @Test func aLinkToAnOldAppIsReplaced() throws {
        let f = try Fixture()
        try FileManager.default.createDirectory(at: f.skillLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: f.skillLink, withDestinationURL: f.root.appendingPathComponent("old/rota.app/Contents/Resources/skills/rota"))

        #expect(f.install.install().isEmpty)

        #expect(f.destination(f.skillLink) == f.skillFolder.path)
    }
}
