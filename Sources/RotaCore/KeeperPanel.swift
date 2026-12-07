import Foundation

/// A folder in the panel's Remote Control section or the settings window's Remote Control tab.
public struct RCFolderRow: Equatable, Sendable, Identifiable {
    public let path: String
    public let name: String
    public let isOn: Bool
    /// The server's state; nil for a folder that is off.
    public let state: String?
    /// What the person does about the state, shown on hover.
    public let hint: String?
    /// A person has to answer Claude Code: the state is drawn in yellow.
    public let needsPerson: Bool
    public var id: String { path }
    public init(path: String, name: String, isOn: Bool, state: String? = nil, hint: String? = nil, needsPerson: Bool = false) {
        self.path = path; self.name = name; self.isOn = isOn; self.state = state; self.hint = hint; self.needsPerson = needsPerson
    }
}

/// What the automatic switch does, in the panel's switch help.
public enum AutoSwitchCopy {
    public static let description = "5H나 WK 한도에 도달하면 여유가 가장 많은 계정으로 넘어갑니다."
}

/// rota-keeper's part of the panel and the settings window, derived from plain values so the rules can be tested.
/// It shows the present only: news of a switch goes to macOS notifications (docs/decisions/status-notices.md).
public struct KeeperPanel: Equatable, Sendable {
    public let autoSwitch: Bool
    /// The folders the person added, on or off, by name.
    public let folders: [RCFolderRow]
    /// The menu bar dot: a folder that is on waits for a person.
    public let problem: Bool

    public static let empty = KeeperPanel(autoSwitch: false, folders: [], problem: false)

    public init(autoSwitch: Bool, folders: [RCFolderRow], problem: Bool) {
        self.autoSwitch = autoSwitch; self.folders = folders; self.problem = problem
    }

    public static func make(state: KeeperState, servers: [RCServerView], timeZone: TimeZone = .current) -> KeeperPanel {
        let folders = servers.map {
            $0.folder.isOn
                ? RCFolderRow(path: $0.folder.path, name: $0.folder.name, isOn: true, state: screenText($0.state, timeZone: timeZone),
                              hint: screenHint($0.state), needsPerson: $0.state.needsPerson)
                : RCFolderRow(path: $0.folder.path, name: $0.folder.name, isOn: false)
        }
        return KeeperPanel(autoSwitch: state.autoSwitch, folders: folders, problem: servers.contains { $0.state.needsPerson })
    }

    /// The panel and the settings window name what a person must do; `rota rc list` keeps `RCServerState.text()`.
    static func screenText(_ state: RCServerState, timeZone: TimeZone) -> String {
        state == .needsTrust ? "폴더 신뢰 필요" : state.text(timeZone: timeZone)
    }

    static func screenHint(_ state: RCServerState) -> String? {
        switch state {
        case .needsTrust: "터미널에서 이 폴더로 claude를 한 번 열고 신뢰를 허용해 주세요."
        case .needsRemoteControl: "터미널에서 claude remote-control을 한 번 실행해 허용해 주세요."
        default: state.hint
        }
    }
}
