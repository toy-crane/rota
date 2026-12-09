import RotaCore
import SwiftUI

struct RotaApp: App {
    /// One model for the app's life, owned here rather than by `@State`: read in `init`, a `@State`
    /// value is not the instance SwiftUI later hands to `body`.
    private static let shared = AppModel()
    private var model: AppModel { Self.shared }
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.accounts

    init() {
        DispatchQueue.main.async { Self.shared.start() }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(state: model.panel, keeper: model.keeperPanel, update: model.updater.notice.version,
                      actions: PanelActions(select: model.select, setAutoSwitch: model.setAutoSwitch,
                                            setFolder: { model.setFolder($0, on: $1) }, chooseFolder: model.chooseFolder,
                                            removeFolder: model.removeFolder, signInDesktop: model.signInDesktop,
                                            signInCLI: model.receiveCLISignIn, cancelCLISignIn: model.cancelCLISignIn,
                                            openSettings: model.openSettings, checkForUpdates: model.checkForUpdates, quit: model.quit))
                .onAppear { model.panelOpened() }
        } label: {
            MenuBarLabelView(model: model, openTab: { settingsTab = $0 })
        }
        .menuBarExtraStyle(.window)

        Window("rota 설정", id: SettingsWindow.id) {
            SettingsView(state: SettingsState(rows: model.settingsRows, busy: model.phase != .idle, cliSignIn: model.cliSignIn,
                                              launchAtLogin: model.launchAtLogin,
                                              menuBarContent: model.menuBarContent, commandLineInstalled: model.commandLineInstalled,
                                              canCheckForUpdates: model.canCheckForUpdates, keeper: model.keeperPanel),
                         actions: SettingsActions(
                            addAccount: model.addAccount, signInAgain: model.signInAgain, remove: model.requestRemove, receiveCLISignIn: model.receiveCLISignIn,
                            submitCode: model.submitCLICode, cancelCLISignIn: model.cancelCLISignIn,
                            dismissCLISignIn: model.dismissCLISignIn,
                            setLaunchAtLogin: model.setLaunchAtLogin, setMenuBarContent: model.setMenuBarContent,
                            installCommandLine: model.installCommandLine, checkForUpdates: model.checkForUpdates,
                            setAutoSwitch: model.setAutoSwitch, setFolder: { model.setFolder($0, on: $1) },
                            chooseFolder: model.chooseFolder, removeFolder: model.removeFolder),
                         tab: $settingsTab,
                         accountSelection: Binding(get: { model.selectedAccount }, set: { model.selectedAccount = $0 }))
                .onAppear { model.settingsOpened() }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

enum SettingsWindow { static let id = "settings" }

/// The menu bar item. It also hands the model SwiftUI's `openWindow`, so an account add can bring the
/// settings window forward for its CLI step.
private struct MenuBarLabelView: View {
    let model: AppModel
    let openTab: (SettingsTab) -> Void
    @Environment(\.openWindow) private var openWindow

    /// A Remote Control folder that is on waits for a person.
    private var problem: Bool { model.keeperPanel.problem }

    var body: some View {
        Group {
            switch model.menuBar {
            case .switching:
                Image(nsImage: MenuBarImage.spinner[model.spinnerFrame % MenuBarImage.spinnerFrameCount])
                    .accessibilityLabel("rota: 전환 중")
            case .icon:
                Image(nsImage: problem ? MenuBarImage.restingWithDot : MenuBarImage.resting)
                    .accessibilityLabel(problem ? "rota, 확인할 일이 있음" : "rota")
            case .usage(let text, let dimmed, let accessibility):
                Image(nsImage: MenuBarImage.usage(text, dimmed: dimmed, dot: problem))
                    .accessibilityLabel(problem ? accessibility + ", 확인할 일이 있음" : accessibility)
            }
        }
        .onAppear {
            model.openSettingsWindow = {
                openTab(.accounts)
                NSApp.activate()
                openWindow(id: SettingsWindow.id)
            }
        }
    }
}
