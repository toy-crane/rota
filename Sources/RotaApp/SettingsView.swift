import RotaCore
import SwiftUI

enum SettingsTab: String { case general, accounts, remoteControl }

/// What the settings window shows; plain values so the window can be drawn for review without live data.
struct SettingsState {
    var rows: [SettingsAccountRow] = []
    var busy = false
    var cliSignIn: CLISignInStatus?
    var batonAccounts = 0
    var launchAtLogin = true
    var menuBarContent = MenuBarContent.iconAndUsage
    var commandLineInstalled = false
    var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발 빌드"
    var canCheckForUpdates = false
    var keeper = KeeperPanel.empty
    /// The account the automatic switch would pick next, by name.
    var nextName: String?
}

struct SettingsActions {
    var addAccount: () -> Void = {}
    var remove: (String) -> Void = { _ in }
    var receiveCLISignIn: (String) -> Void = { _ in }
    var submitCode: (String) -> Void = { _ in }
    var cancelCLISignIn: () -> Void = {}
    var dismissCLISignIn: () -> Void = {}
    var importFromBaton: () -> Void = {}
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var setMenuBarContent: (MenuBarContent) -> Void = { _ in }
    var installCommandLine: () -> Void = {}
    var checkForUpdates: () -> Void = {}
    var setAutoSwitch: (Bool) -> Void = { _ in }
    var setFolder: (String, Bool) -> Void = { _, _ in }
    var chooseFolder: () -> Void = {}
    var removeFolder: (String) -> Void = { _ in }
}

/// The settings window ("rota 설정"): the General, Accounts and Remote Control tabs of the approved "설정 창".
struct SettingsView: View {
    let state: SettingsState
    var actions = SettingsActions()
    @Binding var tab: SettingsTab

    var body: some View {
        TabView(selection: $tab) {
            Tab("일반", systemImage: "gearshape", value: SettingsTab.general) {
                GeneralTab(state: state, actions: actions)
            }
            Tab("계정", systemImage: "person.2", value: SettingsTab.accounts) {
                AccountsTab(state: state, actions: actions)
            }
            Tab("Remote Control", systemImage: "iphone.and.arrow.forward", value: SettingsTab.remoteControl) {
                RemoteControlTab(state: state, actions: actions)
            }
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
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
                    Text("설치됨 · ~/.local/bin/rota").foregroundStyle(.secondary)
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
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("계정 \(state.rows.count)개").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                HStack {
                    Text("계정").frame(maxWidth: .infinity, alignment: .leading)
                    Text("데스크톱").frame(width: 70)
                    Text("CLI").frame(width: 80)
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                Divider()
                if state.rows.isEmpty {
                    Text("저장된 계정이 없습니다.").font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                ForEach(state.rows) { row in
                    AccountLine(row: row, selected: selection == row.id, busy: state.busy || state.cliSignIn?.stage.isActive == true,
                                receive: { actions.receiveCLISignIn(row.id) })
                        .contentShape(Rectangle())
                        .onTapGesture { selection = selection == row.id ? nil : row.id }
                    if row.id != state.rows.last?.id { Divider().padding(.leading, 10) }
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(.background.secondary))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))

            HStack(spacing: 8) {
                Button("+ 계정 추가", action: actions.addAccount).disabled(state.busy || state.cliSignIn?.stage.isActive == true)
                Button("빼기") {
                    if let selection { actions.remove(selection) }
                }
                .disabled(selection == nil || state.busy || state.cliSignIn?.stage.isActive == true)
                Spacer()
                if state.batonAccounts > 0 {
                    Button("Baton에서 가져오기…", action: actions.importFromBaton).disabled(state.busy)
                }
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
            Group {
                if row.desktopSaved { Image(systemName: "checkmark") } else { Text("없음").foregroundStyle(.secondary) }
            }
            .frame(width: 70)
            .accessibilityLabel(row.desktopSaved ? "데스크톱 로그인 저장됨" : "데스크톱 로그인 없음")
            Group {
                if row.cliSaved {
                    Image(systemName: "checkmark").accessibilityLabel("CLI 로그인 저장됨")
                } else {
                    Button("로그인 필요", action: receive)
                        .buttonStyle(.link).font(.system(size: 11, weight: .semibold))
                        .disabled(busy)
                        .help("이 계정의 CLI 로그인을 받습니다.")
                }
            }
            .frame(width: 80)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10).frame(height: 30)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear)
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
                    Text("브라우저가 rota로 돌아오지 않으면 아래 주소에서 로그인하고 받은 코드를 넣어 주세요.")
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

/// The automatic switch and the RC folder list: the folders the person added, with "폴더 추가…" and "빼기" as in the
/// Accounts tab.
private struct RemoteControlTab: View {
    let state: SettingsState
    let actions: SettingsActions
    @State private var selection: String?

    var body: some View {
        Form {
            Section {
                Toggle("자동 전환", isOn: Binding(get: { state.keeper.autoSwitch }, set: actions.setAutoSwitch))
                if state.keeper.autoSwitch {
                    LabeledContent("다음 순번") { Text(state.nextName ?? "없음").foregroundStyle(.secondary) }
                }
                Text(AutoSwitchCopy.description)
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } header: { Text("자동 전환") }

            Section {
                if state.keeper.folders.isEmpty {
                    Text("폴더가 없습니다.").foregroundStyle(.secondary)
                }
                ForEach(state.keeper.folders) { row in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name)
                            Text(row.state.map { status in row.hint.map { "\(status) · \($0)" } ?? status } ?? "꺼짐")
                                .font(.system(size: 11, weight: row.needsPerson ? .semibold : .regular))
                                .foregroundStyle(row.needsPerson ? AnyShapeStyle(attentionYellow) : AnyShapeStyle(.secondary))
                        }
                        Spacer()
                        Toggle(row.name, isOn: Binding(get: { row.isOn }, set: { actions.setFolder(row.path, $0) }))
                            .toggleStyle(.switch).labelsHidden()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { selection = selection == row.id ? nil : row.id }
                    .listRowBackground(selection == row.id ? Color.accentColor.opacity(0.18) : nil)
                }
                HStack(spacing: 8) {
                    Button("폴더 추가…", action: actions.chooseFolder)
                    Button("빼기") {
                        if let selection { actions.removeFolder(selection) }
                    }
                    .disabled(selection == nil)
                    Spacer()
                }
                Text("켜 둔 폴더마다 Remote Control 서버를 계속 띄워 둡니다.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } header: { Text("RC 폴더") }
        }
        .formStyle(.grouped)
        .onChange(of: state.keeper.folders) { _, folders in
            if let selection, !folders.contains(where: { $0.id == selection }) { self.selection = nil }
        }
    }
}
