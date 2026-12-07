import Foundation

/// A link rota puts in the person's home pointing into the app: the `rota` command on the PATH, or the `rota` skill
/// for agents (docs/decisions/agent-cli.md). Because it points into the app, an updated app is picked up as it is.
public struct InstallLink: Sendable {
    public enum State: Equatable, Sendable { case installed, missing, broken, occupied }

    public let link: URL
    /// What the link points at inside the app.
    public let target: URL
    public let home: URL

    public init(link: URL, target: URL, home: URL = Home.url) {
        self.link = link; self.target = target; self.home = home
    }

    public var state: State {
        let fm = FileManager.default
        if let destination = try? fm.destinationOfSymbolicLink(atPath: link.path) {
            let resolved = URL(fileURLWithPath: destination, relativeTo: link.deletingLastPathComponent()).resolvingSymlinksInPath()
            return resolved.path == target.resolvingSymlinksInPath().path && fm.fileExists(atPath: resolved.path) ? .installed : .broken
        }
        return fm.fileExists(atPath: link.path) ? .occupied : .missing
    }

    /// Creates the link; replaces a link that points elsewhere, never a file or folder rota did not make.
    public func install() throws {
        let fm = FileManager.default
        let place = Paths.tilde(link.path, home: home)
        switch state {
        case .installed: return
        case .occupied: throw RotaError("\(place)에 rota가 만들지 않은 파일이나 폴더가 있어 그대로 두었습니다.")
        case .broken: try fm.removeItem(at: link)
        case .missing: break
        }
        guard fm.fileExists(atPath: target.path) else { throw RotaError("앱 안에서 \(target.lastPathComponent)을(를) 찾지 못해 \(place)를 만들지 않았습니다.") }
        try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
    }
}

/// The command line tools the settings window installs together: the command and the skill.
public struct CommandLineInstall: Sendable {
    public let links: [InstallLink]
    public init(links: [InstallLink]) { self.links = links }

    /// Installed only when every link is.
    public var isInstalled: Bool { links.allSatisfy { $0.state == .installed } }

    /// Installs what is missing and leaves what is there. Returns why a link could not be made, one line each.
    public func install() -> [String] {
        links.compactMap { link -> String? in
            do { try link.install(); return nil } catch { return (error as? RotaError)?.message ?? error.localizedDescription }
        }
    }
}
