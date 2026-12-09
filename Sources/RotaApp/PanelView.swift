import RotaCore
import SwiftUI

struct PanelActions {
    var select: (String) -> Void = { _ in }
    var setAutoSwitch: (Bool) -> Void = { _ in }
    var setFolder: (String, Bool) -> Void = { _, _ in }
    var chooseFolder: () -> Void = {}
    var removeFolder: (String) -> Void = { _ in }
    /// The "로그인 필요" section: sign the account's Desktop in again, receive its CLI sign-in, or stop receiving it.
    var signInDesktop: (String) -> Void = { _ in }
    var signInCLI: (String) -> Void = { _ in }
    var cancelCLISignIn: () -> Void = {}
    var openSettings: () -> Void = {}
    var checkForUpdates: () -> Void = {}
    var quit: () -> Void = {}
}

/// The menu bar panel, shaped like macOS's Wi-Fi menu (docs/specs/rota-ui-cleanup/prototype.html):
/// the automatic switch, the signed-in account, the other accounts, the Remote Control folders, then "rota 설정…"
/// and "rota 종료". It sits on the system's panel material; the system accent draws the bars, the switches and the
/// current account, red only a reached limit or an expired sign-in, yellow only a folder waiting for a person.
struct PanelView: View {
    let state: PanelState
    var keeper = KeeperPanel.empty
    /// The newer version the update notice offers; nil hides its line.
    var update: String?
    var actions = PanelActions()
    @State var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                    OtherAccountRow(row: row, enabled: !row.isDisabled) { actions.select(row.id) }
                }
                PanelDivider()
            }
            if !state.signInNeeded.isEmpty {
                SignInNeededSection(rows: state.signInNeeded, busy: state.busy, actions: actions)
                PanelDivider()
            }
            if state.rows.isEmpty {
                Text("rota 설정에서 계정을 추가해 주세요.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PanelMetrics.inset).padding(.vertical, 10)
                PanelDivider()
            }
            RemoteControlSection(keeper: keeper, actions: actions)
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
                NumberBadge(number: row.number, current: false, dimmed: row.isDimmed)
                Text(row.name)
                    .font(.system(size: 13))
                    .foregroundStyle(row.isDimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1).truncationMode(.tail)
                if row.isCLI {
                    Text("CLI")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .overlay(Capsule().strokeBorder(.secondary.opacity(0.6), lineWidth: 0.75))
                        .help("CLI가 이 계정에 로그인해 있습니다.")
                }
                Spacer(minLength: 6)
                if row.isTarget {
                    ProgressView().controlSize(.small)
                } else if row.loginExpired != nil {
                    Text("데스크톱 만료").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.red).lineLimit(1)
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
        .help(row.loginExpired ?? row.failureReason ?? "")
        .accessibilityLabel(row.loginExpired != nil ? "\(row.name), 데스크톱 만료"
                            : "\(row.name), 5H \(row.session.percent), WK \(row.week.percent)\(row.isAtLimit ? ", 한도에 도달" : "")")
    }

    /// "8% · 34%": only a reached number turns red.
    private var usage: some View {
        let session = Text(row.session.percent).foregroundStyle(row.session.atLimit ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
        let week = Text(row.week.percent).foregroundStyle(row.week.atLimit ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
        return Text("\(session)\(Text(" · ").foregroundStyle(.secondary))\(week)")
            .font(.system(size: 12).monospacedDigit())
    }
}

/// "로그인 필요 | 데스크톱 | CLI": each account whose Desktop or CLI sign-in needs a hand, with one cell per part
/// (docs/decisions/sign-in-status.md). A cell that is not ✓ signs that part in again.
private struct SignInNeededSection: View {
    let rows: [SignInNeededRow]
    let busy: Bool
    let actions: PanelActions
    static let desktopWidth: CGFloat = 62
    static let cliWidth: CGFloat = 52

    var body: some View {
        let receiving = rows.contains { $0.cli.look == .busy }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("로그인 필요").frame(maxWidth: .infinity, alignment: .leading)
                Text("데스크톱").frame(width: Self.desktopWidth)
                Text("CLI").frame(width: Self.cliWidth)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, PanelMetrics.inset)
            .padding(.top, 7).padding(.bottom, 3)
            ForEach(rows) { row in
                HStack(spacing: 4) {
                    Text(row.name)
                        .font(.system(size: 12.5, weight: row.isCurrent ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SignInCellView(cell: row.desktop, part: "데스크톱", enabled: !busy) { actions.signInDesktop(row.id) }
                        .frame(width: Self.desktopWidth)
                    SignInCellView(cell: row.cli, part: "CLI", enabled: !busy && !receiving,
                                   cancel: actions.cancelCLISignIn) { actions.signInCLI(row.id) }
                        .frame(width: Self.cliWidth)
                }
                .padding(.horizontal, PanelMetrics.inset)
                .frame(height: 22)
            }
        }
    }
}

/// A dim ✓, a secondary "N일", a red "만료", an accent "로그인", or a spinner with "취소".
private struct SignInCellView: View {
    let cell: SignInCell
    let part: String
    let enabled: Bool
    var cancel: () -> Void = {}
    let action: () -> Void

    var body: some View {
        switch cell.look {
        case .ok:
            Text("✓").font(.system(size: 12)).foregroundStyle(.tertiary).accessibilityLabel("\(part) 로그인 저장됨")
        case .busy:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Button("취소", action: cancel).buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor)
            }
            .accessibilityLabel("\(part) 로그인 받는 중")
        case .expiring, .expired, .missing:
            Button(action: action) {
                Text(cell.text)
                    .font(.system(size: 12, weight: cell.look == .expiring ? .medium : .semibold))
                    .foregroundStyle(color)
                    .underline()
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .help(cell.help ?? "")
            .accessibilityLabel("\(part) 로그인 \(cell.text)")
        }
    }

    private var color: AnyShapeStyle {
        switch cell.look {
        case .expired: AnyShapeStyle(Color.red)
        case .missing: AnyShapeStyle(Color.accentColor)
        default: AnyShapeStyle(.secondary)
        }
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

/// "자동 전환" with its switch. What a switch did goes to macOS notifications, not here (docs/decisions/status-notices.md).
private struct AutoSwitchSection: View {
    let keeper: KeeperPanel
    let setAutoSwitch: (Bool) -> Void

    var body: some View {
        HStack {
            Text("자동 전환").font(.system(size: 13, weight: .semibold))
            Spacer()
            Toggle("자동 전환", isOn: Binding(get: { keeper.autoSwitch }, set: setAutoSwitch))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .help(AutoSwitchCopy.description)
        }
        .padding(.horizontal, PanelMetrics.inset).padding(.top, 7).padding(.bottom, 2)
    }
}

/// Yellow for a folder waiting for a person, the only place the panel uses it.
let attentionYellow = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemYellow : NSColor(srgbRed: 0.72, green: 0.53, blue: 0.0, alpha: 1)
})

/// The Remote Control section: the folders the person added, each with its state and switch, then "폴더 추가…".
/// Nothing is listed until the person adds a folder; what a waiting folder needs shows on hover.
private struct RemoteControlSection: View {
    let keeper: KeeperPanel
    let actions: PanelActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Remote Control")
            ForEach(keeper.folders) { row in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name)
                            .font(.system(size: 13, weight: row.isOn ? .semibold : .regular))
                            .foregroundStyle(row.isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .lineLimit(1).truncationMode(.middle)
                        if let state = row.state {
                            Text(state)
                                .font(.system(size: 11, weight: row.needsPerson ? .semibold : .regular))
                                .foregroundStyle(row.needsPerson ? AnyShapeStyle(attentionYellow) : AnyShapeStyle(.secondary))
                                .help(row.hint ?? "")
                        }
                    }
                    Spacer(minLength: 6)
                    Toggle(row.name, isOn: Binding(get: { row.isOn }, set: { actions.setFolder(row.path, $0) }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
                .padding(.horizontal, PanelMetrics.inset).padding(.vertical, 4)
                .contentShape(Rectangle())
                .contextMenu { Button("목록에서 빼기") { actions.removeFolder(row.path) } }
                .accessibilityElement(children: .combine)
            }
            MenuRow(action: actions.chooseFolder) { Text("폴더 추가…") }
        }
    }
}
