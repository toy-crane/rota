import RotaCore
import SwiftUI

struct PanelActions {
    var select: (String) -> Void = { _ in }
    var setAutoSwitch: (Bool) -> Void = { _ in }
    var setFolder: (String, Bool) -> Void = { _, _ in }
    var chooseFolder: () -> Void = {}
    var openSettings: () -> Void = {}
    var checkForUpdates: () -> Void = {}
    var quit: () -> Void = {}
}

/// The menu bar panel, shaped like macOS's Wi-Fi menu (the approved "첫 화면", "펼쳤을 때" and "문제가 생겼을 때"):
/// the automatic switch, the signed-in account, the other accounts, the Remote Control folders, then "rota 설정…"
/// and "rota 종료". It sits on the system's panel material; the system accent draws the bars, the switches and the
/// current account, red only a reached limit, yellow only a folder waiting for a person.
struct PanelView: View {
    let state: PanelState
    var keeper = KeeperPanel.empty
    /// The newer version the update notice offers; nil hides its line.
    var update: String?
    var batonRunning = false
    var actions = PanelActions()
    @State var expanded = false
    @State var foldersExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if batonRunning {
                Text("Claude Desktop Baton이 켜져 있어 전환하지 않습니다. Baton을 꺼 주세요.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PanelMetrics.inset).padding(.top, 8).padding(.bottom, 2)
            }
            AutoSwitchSection(keeper: keeper, setAutoSwitch: actions.setAutoSwitch)
            PanelDivider()
            if let current = state.current {
                SectionHeader("지금 계정")
                CurrentAccountRow(row: current, expanded: $expanded)
                PanelDivider()
            }
            if !state.others.isEmpty {
                SectionHeader("다른 계정")
                ForEach(state.others) { row in
                    OtherAccountRow(row: row, enabled: !row.isDisabled && !batonRunning) { actions.select(row.id) }
                }
                PanelDivider()
            }
            if state.rows.isEmpty {
                Text("저장된 계정이 없습니다. rota 설정에서 계정을 추가해 주세요.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PanelMetrics.inset).padding(.vertical, 10)
                PanelDivider()
            }
            RemoteControlSection(keeper: keeper, expanded: $foldersExpanded, actions: actions)
            PanelDivider()
            if let update {
                MenuRow(action: actions.checkForUpdates) {
                    Text("새 버전 \(update) 설치…")
                }
                PanelDivider()
            }
            MenuRow(action: actions.openSettings) { Text("rota 설정…") }
            MenuRow(action: actions.quit) { Text("rota 종료") }
        }
        .padding(.vertical, 5)
        .frame(width: PanelMetrics.width)
    }
}

enum PanelMetrics {
    static let width: CGFloat = 300
    /// Text inset from the panel's edge, as in the system's menu bar panels.
    static let inset: CGFloat = 14
    /// The highlight's inset from the panel's edge.
    static let highlightInset: CGFloat = 5
}

private struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, PanelMetrics.inset)
            .padding(.top, 7).padding(.bottom, 3)
    }
}

private struct PanelDivider: View {
    var body: some View {
        Divider().padding(.horizontal, PanelMetrics.inset).padding(.vertical, 5)
    }
}

/// The circle with the account's number: filled with the accent for the signed-in account.
private struct NumberBadge: View {
    let number: Int
    let current: Bool
    var dimmed = false
    var body: some View {
        ZStack {
            if current {
                Circle().fill(Color.accentColor.opacity(0.22))
                Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
            } else {
                Circle().strokeBorder(.secondary.opacity(0.6), lineWidth: 0.75)
            }
            Text("\(number)")
                .font(.system(size: 11, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        }
        .frame(width: 24, height: 24)
        .opacity(dimmed ? 0.6 : 1)
    }
}

/// A thin bar in the accent color, red once the limit is reached.
private struct LimitBar: View {
    let meter: Meter
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(meter.atLimit ? Color.red : Color.accentColor)
                    .frame(width: max(meter.fraction > 0 ? 4 : 0, geometry.size.width * min(1, meter.fraction)))
            }
        }
        .frame(height: 4)
    }
}

private struct CurrentAccountRow: View {
    let row: AccountRow
    @Binding var expanded: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            if row.isExpandable { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                NumberBadge(number: row.number, current: true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(row.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 4)
                        if row.isExpandable {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        limit("5H", row.session)
                        limit("WK", row.week)
                    }
                    if expanded && row.isExpandable {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(row.models, id: \.name) { model in
                                Text(model.line).foregroundStyle(model.meter.atLimit ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
                            }
                            if let resets = row.limitResets { Text(resets.line) }
                        }
                        .font(.system(size: 11))
                        .padding(.top, 2)
                    }
                }
            }
            .padding(.horizontal, PanelMetrics.inset - PanelMetrics.highlightInset)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering && row.isExpandable ? Color.primary.opacity(0.08) : .clear))
            .padding(.horizontal, PanelMetrics.highlightInset)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(row.failureReason ?? "")
        .accessibilityLabel("지금 계정 \(row.name), \(row.session.line("5H")), \(row.week.line("WK"))")
    }

    private func limit(_ label: String, _ meter: Meter) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LimitBar(meter: meter)
            Text(meter.line(label))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(meter.atLimit ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct OtherAccountRow: View {
    let row: AccountRow
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                NumberBadge(number: row.number, current: false, dimmed: row.isAtLimit)
                Text(row.name)
                    .font(.system(size: 13))
                    .foregroundStyle(row.isAtLimit ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1).truncationMode(.tail)
                if row.isNext {
                    Text("다음")
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7).padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        .help("지금 계정이 한도에 닿으면 자동 전환이 이 계정으로 넘어갑니다.")
                }
                if row.isCLI {
                    Text("CLI")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.6), lineWidth: 0.75))
                        .help("Claude Code CLI가 이 계정에 로그인해 있습니다.")
                }
                Spacer(minLength: 6)
                if row.isTarget {
                    ProgressView().controlSize(.small)
                } else {
                    usage
                }
            }
            .padding(.horizontal, PanelMetrics.inset - PanelMetrics.highlightInset)
            .frame(height: 32)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering && enabled ? Color.primary.opacity(0.08) : .clear))
            .padding(.horizontal, PanelMetrics.highlightInset)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(row.failureReason ?? "")
        .accessibilityLabel("\(row.name)\(row.isNext ? ", 다음 순번" : ""), 5H \(row.session.percent), WK \(row.week.percent)\(row.isAtLimit ? ", 한도에 닿음" : "")")
    }

    /// "8% · 34%": only a reached number turns red.
    private var usage: some View {
        let session = Text(row.session.percent).foregroundStyle(row.session.atLimit ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
        let week = Text(row.week.percent).foregroundStyle(row.week.atLimit ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
        return Text("\(session)\(Text(" · ").foregroundStyle(.secondary))\(week)")
            .font(.system(size: 12).monospacedDigit())
    }
}

/// A plain menu line with the system's hover highlight.
private struct MenuRow<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack { label.font(.system(size: 13)); Spacer() }
                .padding(.horizontal, PanelMetrics.inset - PanelMetrics.highlightInset)
                .frame(height: 24)
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Color.primary.opacity(0.08) : .clear))
                .padding(.horizontal, PanelMetrics.highlightInset)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// "자동 전환" with its switch, and under it what last happened (approved "첫 화면" and "문제가 생겼을 때").
private struct AutoSwitchSection: View {
    let keeper: KeeperPanel
    let setAutoSwitch: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("자동 전환").font(.system(size: 13, weight: .semibold))
                Spacer()
                Toggle("자동 전환", isOn: Binding(get: { keeper.autoSwitch }, set: setAutoSwitch))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .help("켜 두면 지금 계정의 5H나 WK가 100%일 때 CLI 로그인이 저장된 다음 순번 계정으로 스스로 넘어갑니다.")
            }
            ForEach(Array(keeper.lines.enumerated()), id: \.offset) { _, line in
                Text(line.text)
                    .font(.system(size: 11, weight: line.emphasized ? .semibold : .regular))
                    .foregroundStyle(line.emphasized ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, PanelMetrics.inset).padding(.top, 7).padding(.bottom, 2)
    }
}

/// The folder in a tinted circle, as in the approved screens.
private struct FolderBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.14))
            Image(systemName: "folder").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.accentColor)
        }
        .frame(width: 24, height: 24)
    }
}

/// Yellow for a folder waiting for a person, the only place the panel uses it.
let attentionYellow = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemYellow : NSColor(srgbRed: 0.72, green: 0.53, blue: 0.0, alpha: 1)
})

/// The Remote Control section: the folders that are on with their state and switch, then "다른 폴더 N개",
/// which opens the other `~/code` repositories and "다른 폴더 선택…" (approved "펼쳤을 때").
private struct RemoteControlSection: View {
    let keeper: KeeperPanel
    @Binding var expanded: Bool
    let actions: PanelActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Remote Control")
            ForEach(keeper.folders) { row in
                HStack(alignment: .top, spacing: 10) {
                    FolderBadge()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if let state = row.state {
                            Text(state)
                                .font(.system(size: 11, weight: row.needsPerson ? .semibold : .regular))
                                .foregroundStyle(row.needsPerson ? AnyShapeStyle(attentionYellow) : AnyShapeStyle(.secondary))
                        }
                        if let hint = row.hint {
                            Text(hint).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 6)
                    Toggle(row.name, isOn: Binding(get: { true }, set: { actions.setFolder(row.path, $0) }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
                .padding(.horizontal, PanelMetrics.inset).padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            Button {
                withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack {
                    Text(keeper.folders.isEmpty ? "폴더 \(keeper.otherFolders.count)개" : "다른 폴더 \(keeper.otherFolders.count)개")
                        .font(.system(size: 13))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(.horizontal, PanelMetrics.inset - PanelMetrics.highlightInset)
                .frame(height: 26)
                .contentShape(Rectangle())
                .padding(.horizontal, PanelMetrics.highlightInset)
            }
            .buttonStyle(.plain)
            if expanded {
                let rows = ForEach(keeper.otherFolders) { row in
                    HStack {
                        Text(row.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Toggle(row.name, isOn: Binding(get: { false }, set: { actions.setFolder(row.path, $0) }))
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    }
                    .padding(.leading, PanelMetrics.inset + 34).padding(.trailing, PanelMetrics.inset)
                    .frame(height: 26)
                }
                if keeper.otherFolders.count > 8 {
                    ScrollView { VStack(spacing: 0) { rows } }.frame(height: 8 * 26)
                } else {
                    rows
                }
                MenuRow(action: actions.chooseFolder) { Text("다른 폴더 선택…") }
                    .padding(.leading, 34)
            }
        }
    }
}
