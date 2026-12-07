import Foundation

/// One line under the "자동 전환" switch: what just happened, or the last automatic switch.
public struct PanelLine: Equatable, Sendable {
    public let text: String
    /// Bold: something that just happened or needs a look.
    public let emphasized: Bool
    public init(_ text: String, emphasized: Bool = false) { self.text = text; self.emphasized = emphasized }
}

/// A folder in the panel's Remote Control section or the settings window's Remote Control tab.
public struct RCFolderRow: Equatable, Sendable, Identifiable {
    public let path: String
    public let name: String
    public let isOn: Bool
    /// The server's state, for folders that are on.
    public let state: String?
    public let hint: String?
    /// A person has to answer Claude Code: the state is drawn in yellow.
    public let needsPerson: Bool
    public var id: String { path }
    public init(path: String, name: String, isOn: Bool, state: String? = nil, hint: String? = nil, needsPerson: Bool = false) {
        self.path = path; self.name = name; self.isOn = isOn; self.state = state; self.hint = hint; self.needsPerson = needsPerson
    }
}

/// What the automatic switch does, in the panel's switch help and the settings window.
public enum AutoSwitchCopy {
    public static let description = "5H나 WK 한도에 닿으면 여유가 가장 많은 계정으로 넘어갑니다."
}

/// rota-keeper's part of the panel, derived from plain values so the rules can be tested.
public struct KeeperPanel: Equatable, Sendable {
    public let autoSwitch: Bool
    public let lines: [PanelLine]
    /// The account the automatic switch would pick, which carries the "다음" badge; nil when it is off.
    public let next: String?
    /// The folders that are on, by name.
    public let folders: [RCFolderRow]
    /// The repositories under `~/code` that are off, shown when "다른 폴더 N개" is open.
    public let otherFolders: [RCFolderRow]
    /// The menu bar dot: a folder needs a person, an automatic switch failed unseen, or no account is next in line.
    public let problem: Bool

    public static let empty = KeeperPanel(autoSwitch: false, lines: [], next: nil, folders: [], otherFolders: [], problem: false)

    public init(autoSwitch: Bool, lines: [PanelLine], next: String?, folders: [RCFolderRow], otherFolders: [RCFolderRow], problem: Bool) {
        self.autoSwitch = autoSwitch; self.lines = lines; self.next = next; self.folders = folders
        self.otherFolders = otherFolders; self.problem = problem
    }

    /// How long a switch reads "방금" and in bold.
    public static let recent: TimeInterval = 30 * 60

    public static func make(state: KeeperState, decision: AutoSwitchDecision, next: String?, servers: [RCServerView],
                            candidates: [URL], names: [String: String], now: Date, timeZone: TimeZone = .current) -> KeeperPanel {
        func short(_ id: String) -> String { shortName(names[id] ?? "계정 \(id.prefix(8))") }
        func clock(_ date: Date) -> String {
            Calendar.current.isDate(date, inSameDayAs: now) ? UsageText.format(date, "HH:mm", timeZone: timeZone)
                : UsageText.format(date, "M월 d일 HH:mm", timeZone: timeZone)
        }

        var lines: [PanelLine] = []
        let paused = state.pausedUntil.flatMap { $0 > now ? $0 : nil }
        if let failure = state.lastFailure, paused != nil || !state.failureSeen {
            lines.append(PanelLine("자동 전환 실패 \(clock(failure.at)) · \(short(failure.from)) → \(short(failure.to))", emphasized: true))
            var detail = failure.message
            if failure.putBack { detail += " \(short(failure.from)) 계정으로 되돌렸습니다." }
            if let paused { detail += " \(UsageText.format(paused, "HH:mm", timeZone: timeZone))까지 쉽니다." }
            lines.append(PanelLine(detail))
        } else if state.autoSwitch, case .waiting(let target, let reason, _, let deadline) = decision {
            lines.append(PanelLine("\(reason.text)에 닿았습니다. 늦어도 \(UsageText.format(deadline, "HH:mm", timeZone: timeZone))에 \(short(target))(으)로 넘어갑니다.",
                                   emphasized: true))
        } else if state.autoSwitch, next == nil {
            lines.append(PanelLine("넘어갈 계정이 없습니다. 모두 한도에 닿았거나 CLI 로그인이 없습니다.", emphasized: true))
        } else if let event = state.lastSwitch {
            if now.timeIntervalSince(event.at) < recent {
                lines.append(PanelLine("방금 \(clock(event.at)) · \(short(event.from)) → \(short(event.to)) (\(event.reason.text))", emphasized: true))
                if event.carried > 0 { lines.append(PanelLine("RC 대화 \(event.carried)개를 이어 붙였습니다.")) }
            } else {
                lines.append(PanelLine("마지막 \(clock(event.at)) · \(short(event.from)) → \(short(event.to))"))
            }
        }

        let folders = servers.map {
            RCFolderRow(path: $0.folder.path, name: $0.folder.name, isOn: true, state: $0.state.text(timeZone: timeZone),
                        hint: $0.state.hint, needsPerson: $0.state.needsPerson)
        }
        let on = Set(servers.map(\.folder.path))
        let others = candidates.map { (url: $0, path: Paths.canonical($0)) }.filter { !on.contains($0.path) }
            .map { RCFolderRow(path: $0.path, name: $0.url.lastPathComponent, isOn: false) }

        let problem = servers.contains { $0.state.needsPerson }
            || (state.lastFailure != nil && !state.failureSeen)
            || (state.autoSwitch && next == nil)
        return KeeperPanel(autoSwitch: state.autoSwitch, lines: lines, next: state.autoSwitch ? next : nil,
                           folders: folders, otherFolders: others, problem: problem)
    }
}
