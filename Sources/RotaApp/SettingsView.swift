import RotaCore
import SwiftUI

enum SettingsTab: String { case general, accounts, remoteControl }

/// What the settings window shows; plain values so the window can be drawn for review without live data.
struct SettingsState {
    var rows: [SettingsAccountRow] = []
    var busy = false
    var cliSignIn: CLISignInStatus?
    var launchAtLogin = true
    var menuBarContent = MenuBarContent.iconAndUsage
    var commandLineInstalled = false
    var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발 빌드"
    var canCheckForUpdates = false
    var keeper = KeeperPanel.empty
}

struct SettingsActions {
    var addAccount: () -> Void = {}
    var signInAgain: (String) -> Void = { _ in }
    var remove: (String) -> Void = { _ in }
    var receiveCLISignIn: (String) -> Void = { _ in }
    var submitCode: (String) -> Void = { _ in }
    var cancelCLISignIn: () -> Void = {}
    var dismissCLISignIn: () -> Void = {}
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var setMenuBarContent: (MenuBarContent) -> Void = { _ in }
    var installCommandLine: () -> Void = {}
    var checkForUpdates: () -> Void = {}
    var setAutoSwitch: (Bool) -> Void = { _ in }
    var setFolder: (String, Bool) -> Void = { _, _ in }
    var chooseFolder: () -> Void = {}
    var removeFolder: (String) -> Void = { _ in }
}

/// The settings window ("rota 설정"): the General, Accounts and Remote Control tabs (docs/specs/rota-ui-cleanup/prototype.html).
/// Every tab has the same fixed size, so switching tabs never resizes the window and long lists scroll inside it.
struct SettingsView: View {
    let state: SettingsState
    var actions = SettingsActions()
    @Binding var tab: SettingsTab
    /// The row picked in the Accounts tab, held by the model so a click in the panel can pick it.
    var accountSelection: Binding<String?> = .constant(nil)

    var body: some View {
        TabView(selection: $tab) {
            Tab("일반", systemImage: "gearshape", value: SettingsTab.general) {
                GeneralTab(state: state, actions: actions)
            }
            Tab("계정", systemImage: "person.2", value: SettingsTab.accounts) {
                AccountsTab(state: state, actions: actions, selection: accountSelection)
            }
            Tab("Remote Control", systemImage: "iphone.and.arrow.forward", value: SettingsTab.remoteControl) {
                RemoteControlTab(state: state, actions: actions)
            }
        }
        .frame(width: SettingsMetrics.width, height: SettingsMetrics.height)
    }
}

/// The content size; with the 52-point title bar that holds the tabs, the window is 480×520 on every tab.
enum SettingsMetrics {
    static let width: CGFloat = 480
    static let height: CGFloat = 468
}

/// A rounded list box, as the Accounts table and the Remote Control folder list draw it.
private struct ListBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct GeneralTab: View {
    let state: SettingsState
    let actions: SettingsActions

    var body: some View {
        Form {
            Toggle("로그인 시 실행", isOn: Binding(get: { state.launchAtLogin }, set: actions.setLaunchAtLogin))
            Picker("메뉴 막대 표시", selection: Binding(get: { state.menuBarContent }, set: actions.setMenuBarContent)) {
                ForEach(MenuBarContent.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            LabeledContent("명령줄 도구") {
                if state.commandLineInstalled {
                    Text("설치됨").foregroundStyle(.secondary)
                } else {
                    Button("명령줄 도구 설치", action: actions.installCommandLine)
                }
            }
            LabeledContent("업데이트") {
                HStack {
                    Text("버전 \(state.version)").foregroundStyle(.secondary)
                    Button("업데이트 확인", action: actions.checkForUpdates).disabled(!state.canCheckForUpdates)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct AccountsTab: View {
    let state: SettingsState
    let actions: SettingsActions
    @Binding var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                HStack {
                    Text("계정").frame(maxWidth: .infinity, alignment: .leading)
                    Text("데스크톱").frame(width: 86)
                    Text("CLI").frame(width: 80)
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(state.rows) { row in
                            AccountLine(row: row, selected: selection == row.id, busy: state.busy || state.cliSignIn?.stage.isActive == true,
                                        receive: { actions.receiveCLISignIn(row.id) }, signInAgain: { actions.signInAgain(row.id) })
                                .contentShape(Rectangle())
                                .onTapGesture { selection = selection == row.id ? nil : row.id }
                            if row.id != state.rows.last?.id { Divider().padding(.leading, 10) }
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .modifier(ListBox())

            HStack(spacing: 8) {
                Button("계정 추가…", action: actions.addAccount).disabled(state.busy || state.cliSignIn?.stage.isActive == true)
                Button("빼기") {
                    if let selection { actions.remove(selection) }
                }
                .disabled(selection == nil || state.busy || state.cliSignIn?.stage.isActive == true)
                Spacer()
            }

            if let status = state.cliSignIn {
                CLISignInBox(status: status, actions: actions)
            }
        }
        .padding(20)
        .onChange(of: state.rows) { _, rows in
            if let selection, !rows.contains(where: { $0.id == selection }) { self.selection = nil }
        }
    }
}

private struct AccountLine: View {
    let row: SettingsAccountRow
    let selected: Bool
    let busy: Bool
    let receive: () -> Void
    let signInAgain: () -> Void

    var body: some View {
        HStack {
            HStack(spacing: 6) {
                Text(row.name).font(.system(size: 13, weight: row.isCurrent ? .semibold : .regular)).lineLimit(1)
                if row.isCurrent {
                    Text("지금")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            desktop.frame(width: 86)
            Group {
                switch row.cli {
                case .saved:
                    Image(systemName: "checkmark").accessibilityLabel("CLI 로그인 저장됨")
                case .missing:
                    Button("로그인 필요", action: receive)
                        .buttonStyle(.link).font(.system(size: 11, weight: .semibold))
                        .disabled(busy)
                        .help("이 계정의 CLI 로그인을 받습니다.")
                case .expiring(let text, let help):
                    Button(action: receive) {
                        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).disabled(busy).help(help)
                    .accessibilityLabel("CLI 로그인 \(text), 다시 로그인")
                case .expired(let help):
                    Button(action: receive) {
                        Text("만료").font(.system(size: 12, weight: .semibold)).foregroundStyle(.red).underline()
                    }
                    .buttonStyle(.plain).disabled(busy).help(help)
                    .accessibilityLabel("CLI 로그인 만료, 다시 로그인")
                }
            }
            .frame(width: 80)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10).frame(height: 30)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
    }

    /// ✓, a secondary "N일 남음" with the exact time on hover, or a red "만료" that signs the account in again.
    @ViewBuilder private var desktop: some View {
        switch row.desktop {
        case .missing:
            Text("없음").foregroundStyle(.secondary).accessibilityLabel("데스크톱 로그인 없음")
        case .saved:
            Image(systemName: "checkmark").accessibilityLabel("데스크톱 로그인 저장됨")
        case .expiring(let text, let help):
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).help(help)
                .accessibilityLabel("데스크톱 로그인 \(text)")
        case .expired(let help):
            Button(action: signInAgain) {
                Text("만료").font(.system(size: 12, weight: .semibold)).foregroundStyle(.red).underline()
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .help(help)
            .accessibilityLabel("데스크톱 로그인 만료, 다시 로그인")
        }
    }
}

/// Receiving one account's CLI sign-in: the browser does it; the address and a code field cover a browser
/// that cannot hand the sign-in back.
private struct CLISignInBox: View {
    let status: CLISignInStatus
    let actions: SettingsActions
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CLI 로그인 · \(status.accountName)").font(.system(size: 13, weight: .semibold))
            switch status.stage {
            case .starting:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("시작하는 중…") }
            case .waiting(let url):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(status.email.map { "브라우저에서 \($0) 계정으로 허용해 주세요." } ?? "브라우저에서 이 계정으로 허용해 주세요.")
                }
                if let url {
                    Text("브라우저가 돌아오지 않으면 받은 코드를 넣어 주세요.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Link("로그인 주소 열기", destination: url).font(.system(size: 12))
                        Button("주소 복사") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }
                        .controlSize(.small)
                    }
                    HStack {
                        TextField("코드", text: $code).textFieldStyle(.roundedBorder)
                            .onSubmit { send() }
                        Button("확인", action: send).disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            case .saving:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("저장하는 중…") }
            case .done:
                Label("CLI 로그인을 저장했습니다.", systemImage: "checkmark.circle")
            case .failed(let message):
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if status.stage.isActive {
                    Button("취소", action: actions.cancelCLISignIn)
                } else {
                    if case .failed = status.stage {
                        Button("다시 시도") { actions.receiveCLISignIn(status.accountId) }
                    }
                    Button("닫기", action: actions.dismissCLISignIn)
                }
            }
        }
        .font(.system(size: 12))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))
    }

    private func send() {
        actions.submitCode(code)
        code = ""
    }
}

/// The automatic switch and the Remote Control folders the person added, with "폴더 추가…" and "빼기" as in the
/// Accounts tab. The list scrolls inside the window once it no longer fits; the buttons stay in view.
private struct RemoteControlTab: View {
    let state: SettingsState
    let actions: SettingsActions
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("자동 전환")
                Spacer()
                Toggle("자동 전환", isOn: Binding(get: { state.keeper.autoSwitch }, set: actions.setAutoSwitch))
                    .toggleStyle(.switch).labelsHidden()
            }
            .padding(.horizontal, 12).frame(minHeight: 38)
            .modifier(ListBox())

            Text("Remote Control 폴더").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 4).padding(.top, 4)
            if !state.keeper.folders.isEmpty {
                ViewThatFits(in: .vertical) {
                    folderList
                    ScrollView { folderList }
                }
                .modifier(ListBox())
            }
            HStack(spacing: 8) {
                Button("폴더 추가…", action: actions.chooseFolder)
                Button("빼기") {
                    if let selection { actions.removeFolder(selection) }
                }
                .disabled(selection == nil)
                Spacer()
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .onChange(of: state.keeper.folders) { _, folders in
            if let selection, !folders.contains(where: { $0.id == selection }) { self.selection = nil }
        }
    }

    private var folderList: some View {
        VStack(spacing: 0) {
            ForEach(state.keeper.folders) { row in
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name)
                            .foregroundStyle(row.isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .lineLimit(1).truncationMode(.middle)
                        if let status = row.state {
                            Text(status)
                                .font(.system(size: 11, weight: row.needsPerson ? .semibold : .regular))
                                .foregroundStyle(row.needsPerson ? AnyShapeStyle(attentionYellow) : AnyShapeStyle(.secondary))
                                .help(row.hint ?? "")
                        }
                    }
                    Spacer()
                    Toggle(row.name, isOn: Binding(get: { row.isOn }, set: { actions.setFolder(row.path, $0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture { selection = selection == row.id ? nil : row.id }
                .background(selection == row.id ? Color.accentColor.opacity(0.18) : .clear)
                if row.id != state.keeper.folders.last?.id { Divider().padding(.leading, 12) }
            }
        }
    }
}
