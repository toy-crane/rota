import AppKit
import IOKit.pwr_mgt
import Network
import RotaCore

/// The login shell's environment for what rota starts, read once off the main thread.
final class LaunchEnvironmentCache: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [String: String]?

    func get() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return value ?? LaunchEnvironment.make(base: ProcessInfo.processInfo.environment, loginPath: nil, home: Home.url)
    }

    func load() {
        let made = LaunchEnvironment.make(base: ProcessInfo.processInfo.environment, loginPath: LaunchEnvironment.loginShellPath(), home: Home.url)
        lock.lock(); value = made; lock.unlock()
    }
}

/// rota-keeper in the menu bar app: the RC folder list and its servers, the automatic switch, and what follows
/// every switch (docs/specs/rota-keeper/spec.md).
extension AppModel {
    static func makeKeeper(paths: AppPaths, claude: ClaudePaths, cli: CLIAccounts, environment: LaunchEnvironmentCache) -> Keeper {
        let table = LiveProcessTable()
        let launcher = LiveProcessLauncher(table: table)
        // ROTA_CLAUDE names a stand-in `claude` for trying rota-keeper on a sample ROTA_HOME without starting Claude Code.
        let standIn = ProcessInfo.processInfo.environment["ROTA_CLAUDE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let locate: @Sendable () -> URL? = { standIn ?? ClaudeCodeLocator.find(environment: environment.get()) }
        let account: @Sendable () -> String? = { cli.current().identity?.account }
        let supervisor = RCSupervisor(
            folders: RCFolderStore(file: paths.rcFolders), stateFile: paths.rcServers, logDir: paths.rcLogs,
            table: table, launcher: launcher, answers: ClaudeCodeAnswers(globalConfig: CLIPaths.live.globalConfig),
            claude: locate, environment: { environment.get() },
            createSessionInDir: { UserDefaults.standard.bool(forKey: RCServerOptions.createSessionInDirKey) },
            cliAccount: account)
        let carry = CarryOver(stateFile: paths.rcCarried, logDir: paths.rcLogs, registry: claude.cliSessions, table: table,
                              launcher: launcher, holder: { Bundle.main.executableURL?.resolvingSymlinksInPath() },
                              claude: locate, environment: { environment.get() }, cliAccount: account)
        return Keeper(supervisor: supervisor, carry: carry, store: KeeperStore(file: paths.keeper))
    }

    var keeperPanel: KeeperPanel {
        KeeperPanel.make(state: keeperState, servers: servers)
    }

    /// The usage the automatic switch may act on: fetched successfully, with when.
    var readings: [String: UsageReading] {
        usage.compactMapValues { entry in
            guard entry.failure == nil, let value = entry.usage, let checked = entry.checked else { return nil }
            return UsageReading(usage: value, readAt: checked)
        }
    }

    /// Servers start once the login shell's PATH is known, so their sessions find the person's tools.
    func startKeeper() {
        keeperState = keeper.store.load()
        let environment = launchEnvironment
        Task.detached {
            environment.load()
            await MainActor.run { self.keeperReady() }
        }
    }

    private func keeperReady() {
        keeperTick()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.keeperTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        keeperTimer = timer

        // A server that gave up while the network was down, or while the Mac slept, tries again at once.
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                if up && self.networkWasDown { self.keeper.supervisor.retryNow(); self.keeperTick() }
                self.networkWasDown = !up
            }
        }
        monitor.start(queue: DispatchQueue(label: "rota.network"))
        pathMonitor = monitor
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keeper.supervisor.retryNow(); self?.keeperTick() }
        }
    }

    /// At least once a minute: servers checked and started, reopened conversations checked.
    func keeperTick() {
        servers = keeper.tick()
        keeperState = keeper.store.load()
        updateSleepAssertion()
    }

    func keeperPanelOpened() {
        if keeperState.lastFailure != nil && !keeperState.failureSeen {
            keeperState = keeper.store.update { $0.failureSeen = true }
        }
    }

    // MARK: the RC folder list

    /// Turns a folder on or off, adding it when it is not listed, as the panel's switches, the settings window and
    /// `rota rc on|off` do. Returns why a folder could not be added; with `showErrors` that reason is also shown in an alert.
    @discardableResult
    func setFolder(_ path: String, on: Bool, showErrors: Bool = true) -> String? {
        var failure: String?
        if !on { pendingTrust[Paths.canonical(URL(fileURLWithPath: path))] = nil }
        if on {
            do { try keeper.supervisor.turnOn(URL(fileURLWithPath: path)) } catch {
                failure = error.message
            }
        } else {
            keeper.supervisor.turnOff(path)
        }
        keeperTick()
        if let failure, showErrors {
            closePanel()
            present(AlertContent(title: "폴더를 넣지 못했습니다", message: failure, buttons: ["확인"]))
        }
        return failure
    }

    /// `rota rc on <folder> --trust` and "폴더 추가…": the person named or picked the folder, so its trust goes into
    /// Claude Code's config before it is turned on (docs/decisions/remote-control-servers.md). Returns why it failed, or
    /// what happened to the trust. Waiting for Claude Code's config lock can take up to 10 s, so the trust is written
    /// off the main thread and the folder is turned on back on it.
    func trustAndTurnOn(_ path: String, done: @escaping (_ error: String?, _ trust: FolderTrust?) -> Void) {
        let supervisor = keeper.supervisor
        let folder = URL(fileURLWithPath: path)
        let key = Paths.canonical(folder), token = UUID()
        pendingTrust[key] = token
        Task {
            let trusted = await Task.detached { () -> Result<FolderTrust, RCFolderError> in
                Result { () throws(RCFolderError) in try supervisor.trust(folder, lockTimeout: 10) }
            }.value
            defer { keeperTick() }
            guard pendingTrust[key] == token else {
                done("켜기 전에 이 폴더를 끄거나 목록에서 빼서 켜지 않았습니다.", nil)
                return
            }
            pendingTrust[key] = nil
            do throws(RCFolderError) {
                let trust = try trusted.get()
                _ = try keeper.supervisor.turnOn(folder)
                done(nil, trust)
            } catch {
                done(error.message, nil)
            }
        }
    }

    /// Takes a folder off the list and stops rota's server for it, as the settings window's "빼기", the panel row's
    /// "목록에서 빼기" and `rota rc remove` do.
    func removeFolder(_ path: String) {
        pendingTrust[Paths.canonical(URL(fileURLWithPath: path))] = nil
        keeper.supervisor.remove(path)
        keeperTick()
    }

    /// "폴더 추가…": any git repository the person picks, trusted in Claude Code's config as `rota rc on --trust` does.
    func chooseFolder() {
        closePanel()
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "추가"
        panel.message = "Remote Control을 켤 git 저장소를 고르세요."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        trustAndTurnOn(url.path) { failure, _ in
            if let failure { self.present(AlertContent(title: "폴더를 넣지 못했습니다", message: failure, buttons: ["확인"])) }
        }
    }

    /// Keeps the Mac from idle sleep while any folder is on.
    private func updateSleepAssertion() {
        let wanted = !keeper.supervisor.folders.active().isEmpty
        if wanted, sleepAssertion == 0 {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "rota keeps Remote Control servers reachable" as CFString, &id) == kIOReturnSuccess {
                sleepAssertion = id
            }
        } else if !wanted, sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
    }

    // MARK: the automatic switch

    func setAutoSwitch(_ on: Bool) {
        keeperState = keeper.store.update {
            $0.autoSwitch = on
            if !on { $0.waitingSince = nil }
        }
        evaluateAutoSwitch()
    }

    /// Run after each usage refresh: at a limit, it waits for quiet sessions, then switches on its own.
    func evaluateAutoSwitch() {
        let state = keeper.store.load()
        keeperState = state
        func decide(working: Int) -> AutoSwitchDecision {
            rules.decide(state: state, now: now, current: current?.account, accounts: accounts, usage: readings,
                         cliSaved: cliSignIns.usable(now: now), working: working, busy: isBusy || keeper.supervisor.isRestarting)
        }
        var result = decide(working: 0)
        // At a limit, which accounts can take the CLI decides the target: a `/login` in a terminal since the last read
        // counts.
        switch result {
        case .noTarget, .waiting, .switchNow:
            if now.timeIntervalSince(cliReadAt) > 60 { refreshCLI(); result = decide(working: 0) }
        default: break
        }
        // Counting working sessions reads many files: only when a switch would otherwise start.
        if case .switchNow = result {
            result = decide(working: max(switcher.workingSessions(), RecentActivity.conversations(projects: claude.projects)))
        }
        decision = result
        let noTarget = Notices.noTargetEpisode(result, notified: noTargetNotified)
        noTargetNotified = noTarget.notified
        if noTarget.send {
            notifier.post(Notices.noTarget(allAtLimit: Notices.allAtLimit(accounts: accounts, current: current?.account, usage: readings)))
        }
        switch result {
        case .waiting(_, _, let since, _):
            if state.waitingSince == nil { keeperState = keeper.store.update { $0.waitingSince = since } }
        case .switchNow(let target, let reason):
            guard let from = current?.account else { return }
            keeperState = keeper.store.update { $0.waitingSince = nil }
            startSwitch(to: target, origin: .automatic(from: from, reason: reason))
        default:
            if result.endsWait, state.waitingSince != nil { keeperState = keeper.store.update { $0.waitingSince = nil } }
        }
    }

    /// No alert waits for a click: a notification tells what happened, a failure rests 30 minutes and returns the
    /// account to put back on its own, and `rota status` keeps the details for whoever looks later.
    func finishAutomaticSwitch(from: String, to: String, reason: LimitReason, result: SwitchResult, carried: Int) -> String? {
        let failure: String?
        switch (result.error, result.cli) {
        case (let error?, _): failure = error.message
        case (nil, .failed(let message)?): failure = "CLI가 따라오지 못했습니다. \(message)"
        case (nil, .notSaved?): failure = "이 계정의 CLI 로그인이 저장돼 있지 않아 CLI가 따라오지 못했습니다."
        default: failure = nil
        }
        let now = Date()
        guard let failure else {
            keeperState = keeper.store.update {
                $0.lastSwitch = AutoSwitchEvent(at: now, from: from, to: to, reason: reason, carried: carried)
            }
            notifier.post(Notices.autoSwitched(from: name(from), to: name(to)))
            return nil
        }
        // A CLI that did not follow has no single fact to give; the title says enough. Claude not taking the saved
        // sign-in says so, and that the account is skipped from now on.
        if result.error != nil, DesktopSignIn.rejects(result.failure) {
            notifier.post(Notices.autoSwitchRejected(name(to)))
        } else {
            notifier.post(Notices.autoSwitchFailed(result.error == nil ? nil : result.failure))
        }
        // Claude Desktop is on the target only when its sign-in changed; then it goes back to where the CLI still is.
        let putBack = result.signInChanged && store.load(from) != nil
        keeperState = keeper.store.update {
            $0.lastFailure = AutoSwitchFailure(at: now, from: from, to: to, reason: reason, message: failure, putBack: putBack)
            $0.pausedUntil = now.addingTimeInterval(rules.pauseAfterFailure)
            $0.failureSeen = false
        }
        return putBack ? from : nil
    }

    func recordPutBackFailure(_ message: String) {
        keeperState = keeper.store.update {
            $0.lastFailure?.putBack = false
            if let failure = $0.lastFailure { $0.lastFailure?.message = failure.message + " 되돌리기도 실패했습니다: \(message)" }
        }
    }
}
