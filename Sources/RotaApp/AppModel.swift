import AppKit
import Network
import Observation
import RotaCore
import ServiceManagement

/// Live state behind the menu bar panel and the settings window.
@MainActor @Observable
final class AppModel {
    let claude: ClaudePaths
    let paths: AppPaths
    let store: AccountStore
    let switcher: Switcher
    let client: UsageClient
    let usageCache: UsageCache
    let cli: CLIAccounts
    let updater = AppUpdater()
    /// Switch news and things a person has to do, as macOS notifications.
    let notifier = Notifier()
    /// rota-keeper: the RC folder list and its servers, conversations reopened after a switch, the automatic switch.
    let keeper: Keeper
    let rules = AutoSwitchRules()
    /// The environment servers and reopened conversations start with, read from the login shell once at launch.
    let launchEnvironment = LaunchEnvironmentCache()

    private(set) var accounts: [SavedAccount] = []
    private(set) var current: Identity?
    private(set) var usage: [String: UsageEntry] = [:]
    private(set) var phase: Phase = .idle { didSet { syncSpinner() } }
    private(set) var launchAtLogin = false
    private(set) var commandLineInstalled = false
    private(set) var cliState: CLIState?
    /// Which accounts have a saved CLI sign-in and when each ends, read when the CLI is refreshed.
    private(set) var cliSignIns = CLISignIns()
    private(set) var now = Date()
    private(set) var menuBarContent = MenuBarContent.load()
    /// Receiving one account's CLI sign-in, shown in the Accounts tab.
    private(set) var cliSignIn: CLISignInStatus?
    /// The row picked in the Accounts tab; a click on an expired account in the panel picks it.
    var selectedAccount: String?
    /// The expiry notices already sent (docs/specs/login-expiry/spec.md).
    @ObservationIgnored private let signInNotices: SignInNoticeStore
    private var addingSince: Date? { didSet { syncSpinner() } }
    private(set) var spinnerFrame = 0
    /// Opens the settings window; set by a view, which holds SwiftUI's `openWindow`.
    @ObservationIgnored var openSettingsWindow: () -> Void = {}
    @ObservationIgnored private var spinnerTimer: Timer?
    /// Claude's log size when it reopened signed out; an account loading after it ends the Desktop step of an add.
    @ObservationIgnored private var addingLogOffset: UInt64?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var fetching: Set<String> = []
    @ObservationIgnored private var control: ControlServer?
    @ObservationIgnored private var runner: CLISignInRunner?
    /// Alerts open right now; an update must not relaunch the app under one (a switch alert may lead to put back).
    @ObservationIgnored private var alertsOpen = 0
    /// The signed-in account the person removed: not saved again on its own while Claude stays on it.
    @ObservationIgnored private var removedSignedIn: String?

    // rota-keeper (AppModel+Keeper.swift)
    var keeperState = KeeperState()
    var servers: [RCServerView] = []
    var decision: AutoSwitchDecision = .off
    /// "넘어갈 계정이 없습니다" went out for the stretch the automatic switch is in.
    @ObservationIgnored var noTargetNotified = false
    @ObservationIgnored var keeperTimer: Timer?
    @ObservationIgnored var sleepAssertion: UInt32 = 0
    /// Folders whose trust is being written off the main thread, so a later off or remove wins over that turn-on.
    @ObservationIgnored var pendingTrust: [String: UUID] = [:]
    @ObservationIgnored var pathMonitor: NWPathMonitor?
    @ObservationIgnored var networkWasDown = false
    @ObservationIgnored var wakeObserver: NSObjectProtocol?
    /// When the CLI was last read, so the automatic switch reads it again at a limit at most once a minute.
    @ObservationIgnored var cliReadAt = Date.distantPast
    /// An account whose Desktop sign-in was just saved, until its CLI step starts or is skipped.
    @ObservationIgnored var cliStepPending: String?

    var panel: PanelState {
        PanelState.make(accounts: accounts, current: current, usage: usage, phase: phase, now: now, cli: cliState,
                        cliSignIns: cliSignIns, cliBusy: cliSignIn?.stage.isActive == true ? cliSignIn?.accountId : nil)
    }
    var settingsRows: [SettingsAccountRow] { SettingsAccountRow.make(accounts: accounts, current: current, cli: cliSignIns, now: now) }
    /// A switch, an account add, or an update about to quit the app: no new switch may start.
    var isBusy: Bool { phase != .idle || updater.isInstalling }
    var menuBar: MenuBarLabel {
        MenuBarLabel.make(accounts: accounts, current: current, usage: usage, phase: phase, content: menuBarContent,
                          waitingForSignIn: addingSince != nil)
    }

    init(claude: ClaudePaths = .live, paths: AppPaths = .live) {
        self.claude = claude
        self.paths = paths
        store = AccountStore(paths: paths)
        cli = CLIAccounts(paths: .live, credentials: SecurityCLICredentials(), saved: KeychainSecrets(), store: store)
        switcher = Switcher(claude: claude, paths: paths, store: store, app: LiveClaude(), cli: cli)
        client = UsageClient(userAgent: ClaudeKeychain.userAgent(claudeApp: LiveClaude.appURL), key: { try ClaudeKeychain.cookieKey() })
        usageCache = UsageCache(file: paths.usageCache)
        signInNotices = SignInNoticeStore(file: paths.signInNotices)
        keeper = Self.makeKeeper(paths: paths, claude: claude, cli: cli, environment: launchEnvironment)
    }

    func start() {
        // SwiftUI may build the App value more than once; the model starts once.
        guard timer == nil else { return }
        setUpLaunchAtLogin()
        // Switches asked for on the command line are carried out here, like a click in the panel.
        control = try? ControlServer(socket: paths.controlSocket) { [weak self] request, reply in
            Task { @MainActor in self?.handle(request, reply) }
        }
        updater.mayRelaunch = { [weak self] in
            guard let self else { return true }
            // A CLI sign-in being received would lose its tokens with the app; it holds the relaunch too.
            return UpdateGate.mayRelaunch(phase: phase, alertOpen: alertsOpen > 0) && cliSignIn?.stage.isActive != true
        }
        updater.start()
        notifier.open = { [weak self] target in
            switch target {
            case .panel: Notifier.openPanel()
            case .accounts: self?.openSettingsWindow()
            }
        }
        notifier.start()
        tick()
        refreshCLI()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                // A held update relaunch goes ahead only from this timer, never from tick() itself: a switch
                // calls tick() as it ends, before its result alert (and put back) is shown.
                self?.updater.resumeIfAllowed()
                self?.tick()
            }
        }
        // Common modes keep the Mac minded while an alert waits for a person who is not there.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        startKeeper()
    }

    // MARK: refresh

    func tick() {
        now = Date()
        // A switch or an update about to quit leaves Claude's files alone; an add watches them for the new sign-in.
        guard (phase == .idle && !updater.isInstalling) || phase == .adding else { return }
        current = ClaudeLog.current(claude.log)
        if let removed = removedSignedIn, let current, current.account != removed { removedSignedIn = nil }
        if current?.account != removedSignedIn { switcher.saveCurrentIfNew() }
        if phase == .adding, let offset = addingLogOffset, ClaudeLog.identity(in: claude.log, after: offset) != nil,
           let added = switcher.saveCurrent() {
            phase = .idle; addingSince = nil; addingLogOffset = nil
            // Marked now: the notices below run before the CLI step starts.
            cliStepPending = added.accountId
            Task { await afterDesktopSignIn(added) }
        }
        if let since = addingSince, now.timeIntervalSince(since) > 15 * 60 { phase = .idle; addingSince = nil; addingLogOffset = nil }
        accounts = store.all()
        usage = usage.filter { id, _ in accounts.contains { $0.accountId == id } }
        notifySignInExpiry()
        refreshUsage(panelOpening: false)
        evaluateAutoSwitch()
    }

    func panelOpened() {
        now = Date()
        keeperPanelOpened()
        updater.panelOpened()
        refreshCLI()
        refreshUsage(panelOpening: true)
    }

    func settingsOpened() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        commandLineInstalled = CommandLineTool.isInstalled
        refreshCLI()
    }

    private func refreshUsage(panelOpening: Bool) {
        for account in accounts where !fetching.contains(account.accountId) {
            let entry = usage[account.accountId] ?? UsageEntry()
            guard UsageSchedule.isDue(lastAttempt: entry.lastAttempt, now: now, panelOpening: panelOpening) else { continue }
            fetching.insert(account.accountId)
            usage[account.accountId, default: UsageEntry()].lastAttempt = now
            // The signed-in account uses Claude's live cookies; the others their saved copies.
            let signIn = account.accountId == current?.account ? ((try? SignInStore.read(claude)) ?? account.signIn) : account.signIn
            let id = account.accountId, org = account.orgId
            Task {
                let result = await client.usage(orgId: org, signIn: signIn, includeLimitResets: true)
                var entry = usage[id] ?? UsageEntry()
                switch result {
                case .success(let value):
                    entry.usage = value; entry.failure = nil; entry.checked = Date()
                    usageCache.store(id, UsageSnapshot(usage: value, fetchedAt: Date()))
                case .failure(let failure): entry.failure = failure
                }
                usage[id] = entry
                fetching.remove(id)
                if case .success = result { await fillNames(id: id, org: org, signIn: signIn) }
            }
        }
    }

    /// Saves the CLI's sign-in when it belongs to a saved account (a `/login` in a terminal), and reads who the CLI is on.
    func refreshCLI() {
        cliReadAt = Date()
        cli.saveCurrent()
        cliState = cli.current()
        cliSignIns = cli.signIns()
    }

    private func fillNames(id: String, org: String, signIn: SignIn) async {
        guard let saved = store.load(id), saved.email == nil || saved.orgName == nil else { return }
        let info = await client.accountInfo(orgId: org, signIn: signIn)
        guard var latest = store.load(id), info.email != nil || info.orgName != nil else { return }
        latest.email = latest.email ?? info.email
        latest.orgName = latest.orgName ?? info.orgName
        try? store.save(latest)
        accounts = store.all()
    }

    // MARK: switching

    func select(_ id: String) {
        guard !isBusy else { return }
        let account = store.load(id)
        let signIn = account.map { DesktopSignIn.state(of: $0, current: current?.account, now: Date()) } ?? .ok
        // An account whose Desktop sign-in expired or is missing never quits Claude: it is signed in again instead,
        // as its "데스크톱" cell in "로그인 필요" does.
        if id != current?.account, !signIn.isUsable || account.map({ !($0.signIn.hasTokens && $0.signIn.hasSessionKey) }) == true {
            signInDesktop(id)
            return
        }
        let decision = SwitchDecision.onSelect(id, current: current, working: switcher.workingSessions(), signIn: signIn)
        guard decision != .none else { return }
        closePanel()
        if case .confirm(let working) = decision {
            // A CLI sign-in that ended or is missing leaves the CLI where it is: the alert says so.
            let cliOn = cliState?.identity
            let stays = cliOn.flatMap { identity in accounts.first { $0.identity == identity } }.map { name($0.accountId) }
            let cli = cliOn?.account == id ? CLISignInState.ok : cliSignIns.state(of: id, now: now)
            guard show(Alerts.confirmSwitch(to: name(id), working: working, cliStaysOn: stays, cli: cli)) == 0 else { return }
        }
        startSwitch(to: id)
    }

    /// A change asked for on the command line. A switch is refused where the panel would ask, otherwise run as a
    /// click; the RC folder list and the automatic switch change as the panel's switches change them.
    /// The outcome goes back to the command before any alert is shown.
    private func handle(_ request: ControlRequest, _ reply: ControlReply) {
        switch request.action {
        case .switchAccount: break
        case .rcOn where request.trust:
            trustAndTurnOn(request.folder ?? "") { error, trust in reply.send(.done(error: error, trust: trust)) }
            return
        case .rcOn, .rcOff:
            let error = setFolder(request.folder ?? "", on: request.action == .rcOn, showErrors: false)
            reply.send(.done(error: error))
            return
        case .rcRemove:
            removeFolder(request.folder ?? "")
            reply.send(.done(error: nil))
            return
        case .autoOn, .autoOff:
            setAutoSwitch(request.action == .autoOn)
            reply.send(.done(error: nil))
            return
        }
        current = ClaudeLog.current(claude.log)
        let target = store.load(request.accountId)
        let signIn = target.map { DesktopSignIn.state(of: $0, current: current?.account, now: Date()) } ?? .ok
        if let refusal = SwitchGate.refusal(for: request, busy: isBusy, current: current?.account,
                                            working: switcher.workingSessions(), isSaved: target != nil, signIn: signIn) {
            reply.send(.refused(refusal))
            return
        }
        reply.send(.accepted)
        closePanel()
        startSwitch(to: request.accountId) { result in reply.send(.done(error: result.error?.message)) }
    }

    /// How a switch began: a click or a command, rota's own automatic switch, or rota putting back the account an
    /// automatic switch failed to leave. Only a click or a command shows alerts.
    enum SwitchOrigin { case person, automatic(from: String, reason: LimitReason), putBack }

    func startSwitch(to id: String, origin: SwitchOrigin = .person, onFinish: ((SwitchResult) -> Void)? = nil) {
        guard let target = store.load(id) else { return }
        phase = .switching(accountId: id)
        // The conversations rota's servers run at the moment the switch begins.
        let plan = keeper.plan()
        Task {
            let result = await switcher.switchTo(target, keepFromDesktop: plan.sessionIds)
            // Once the CLI has moved, rota's servers follow it and their conversations are reopened there.
            let carried = await keeper.follow(plan, cliMoved: result.error == nil && result.cli == .moved)
            // An automatic switch's outcome (and a failure's pause) is recorded while the switch still holds the
            // app busy, so the tick below cannot start another automatic switch first.
            var putBack: String?
            if case .automatic(let from, let reason) = origin {
                putBack = finishAutomaticSwitch(from: from, to: id, reason: reason, result: result, carried: carried)
            }
            phase = .idle
            usage[id]?.lastAttempt = nil
            tick()
            refreshCLI()
            keeperTick()
            onFinish?(result)
            switch origin {
            case .automatic:
                if let putBack { startSwitch(to: putBack, origin: .putBack) }
                return
            case .putBack:
                if let error = result.error { recordPutBackFailure(error.message) }
                return
            case .person: break
            }
            if result.error != nil {
                let previous = result.previous?.account
                let canPutBack = result.signInChanged && previous.map { $0 != id && store.load($0) != nil } == true
                present(Alerts.switchFailed(to: name(id), fact: result.failure?.fact, canPutBack: canPutBack)) { choice in
                    if choice == 0, canPutBack, let previous, !self.isBusy { self.startSwitch(to: previous) }
                }
            } else {
                // A switch the person started tells nothing more unless the CLI needs them (docs/decisions/status-notices.md).
                switch result.cli {
                case .notSaved?: notifier.post(Notices.cliNotFollowing(to: name(id)))
                case .failed?: notifier.post(Notices.cliFailed(to: name(id)))
                default: break
                }
            }
        }
    }

    // MARK: adding and removing (settings window)

    /// A "데스크톱" cell in the panel's "로그인 필요", or an other account whose Desktop sign-in cannot be used.
    func signInDesktop(_ id: String) {
        closePanel()
        signInAgain(id)
    }

    /// "만료" in the Accounts tab: asks, then signs that account in again through the add flow. A saved sign-in clears
    /// the expiry.
    func signInAgain(_ id: String) {
        guard !isBusy, cliSignIn?.stage.isActive != true else { return }
        selectedAccount = id
        guard show(Alerts.confirmSignInAgain(name(id), working: switcher.workingSessions())) == 0 else { return }
        addAccount(signingInAgain: id)
    }

    /// Step 1: Claude reopens signed out on this Mac only; the person signs in there.
    func addAccount() { addAccount(signingInAgain: nil) }

    private func addAccount(signingInAgain again: String?) {
        guard !isBusy else { return }
        cliSignIn = nil
        removedSignedIn = nil
        phase = .adding
        addingLogOffset = ClaudeLog.size(claude.log)
        Task {
            let result = await switcher.addAccount()
            if let error = result.error {
                phase = .idle
                addingLogOffset = nil
                present(AlertContent(title: "Claude를 로그아웃시키지 못했습니다", message: error.message, buttons: ["확인"]))
            } else {
                addingSince = Date()
                present(again.map { Alerts.signInAgainReady(name($0)) } ?? Alerts.addAccountReady)
            }
            tick()
        }
    }

    /// Step 2 follows on its own once the Desktop sign-in is saved: the CLI sign-in, with the account's email filled in.
    private func afterDesktopSignIn(_ added: SavedAccount) async {
        defer { cliStepPending = nil }
        accounts = store.all()
        refreshCLI()
        guard !cli.hasSavedSignIn(added.accountId) else { return }
        // Shown, and holding off an update's relaunch, from now on, while the email is looked up.
        cliSignIn = CLISignInStatus(accountId: added.accountId, accountName: name(added.accountId), email: added.email, stage: .starting)
        var email = added.email
        if email == nil {
            let info = await client.accountInfo(orgId: added.orgId, signIn: added.signIn)
            email = info.email
            if var latest = store.load(added.accountId), info.email != nil || info.orgName != nil {
                latest.email = latest.email ?? info.email
                latest.orgName = latest.orgName ?? info.orgName
                try? store.save(latest)
                accounts = store.all()
            }
        }
        openSettingsWindow()
        guard let account = store.load(added.accountId) else { cliSignIn = nil; return }
        startCLISignIn(account, email: email)
    }

    /// Step 2 alone, from an account's "로그인 필요".
    func receiveCLISignIn(_ id: String) {
        guard cliSignIn?.stage.isActive != true, !updater.isInstalling, let account = store.load(id) else { return }
        startCLISignIn(account, email: account.email)
    }

    private func startCLISignIn(_ account: SavedAccount, email: String?) {
        let id = account.accountId
        cliSignIn = CLISignInStatus(accountId: id, accountName: name(id), email: email, stage: .starting)
        let runner = CLISignInRunner(account: account, email: email, cli: cli, parent: paths.cliSignInDir) { [weak self] stage in
            guard let self, self.cliSignIn?.accountId == id else { return }
            self.cliSignIn?.stage = stage
            if !stage.isActive { self.runner = nil; self.refreshCLI() }
            // One started from the panel has no window showing it: the Accounts tab's box says why and offers "다시 시도".
            if case .failed = stage { self.openSettings() }
        }
        self.runner = runner
        runner.start()
    }

    func submitCLICode(_ code: String) { runner?.submit(code: code) }

    func cancelCLISignIn() {
        // The runner lives until its process has exited and its temporary folder is gone.
        runner?.cancel()
        runner = nil
        cliSignIn = nil
    }

    func dismissCLISignIn() {
        guard cliSignIn?.stage.isActive != true else { return }
        cliSignIn = nil
    }

    func requestRemove(_ id: String) {
        guard !isBusy else { return }
        guard show(Alerts.confirmRemove(name(id))) == 0 else { return }
        if id == current?.account { removedSignedIn = id }
        if let account = store.load(id) { RunSignIn(account: account, paths: paths, cli: cli).remove() }
        try? store.remove(id)
        cli.forget(id)
        cliSignIns.saved.remove(id)
        usage[id] = nil
        tick()
    }

    /// Sends each expiring, expired, and missing sign-in notice once, remembered across launches. The account being
    /// added is not told its CLI sign-in is missing while it is being received.
    private func notifySignInExpiry() {
        let sent = signInNotices.load()
        let adding = cliSignIn?.stage.isActive == true ? cliSignIn?.accountId : cliStepPending
        func due() -> (notices: [Notice], sent: [String: Set<String>]) {
            SignInNotices.due(accounts: accounts, current: current?.account, now: now, sent: sent,
                              cli: cliSignIns, cliAccount: cliState?.identity?.account, adding: adding)
        }
        // What was read at the last refresh may be old (none yet at launch, or a `/login` in a terminal since):
        // read the CLI again before telling anyone. A record that only drops a key is saved all the same.
        if !due().notices.isEmpty { refreshCLI() }
        let due = due()
        guard due.sent != sent else { return }
        signInNotices.save(due.sent)
        due.notices.forEach(notifier.post)
    }

    // MARK: settings

    func setLaunchAtLogin(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func setUpLaunchAtLogin() {
        let key = "didSetUpLaunchAtLogin"
        if !UserDefaults.standard.bool(forKey: key) {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: key)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setMenuBarContent(_ content: MenuBarContent) {
        menuBarContent = content
        content.save()
    }

    func installCommandLine() {
        defer { commandLineInstalled = CommandLineTool.isInstalled }
        do {
            try CommandLineTool.install()
            show(Alerts.commandLineInstalled(onPath: CommandLineTool.isOnPath()))
        } catch {
            show(Alerts.commandLineFailed((error as? RotaError)?.message ?? error.localizedDescription))
        }
    }

    /// The panel's update line and the General tab's button both open the update window.
    func checkForUpdates() {
        closePanel()
        updater.checkForUpdates()
    }

    var canCheckForUpdates: Bool { updater.isAvailable }

    func openSettings() {
        closePanel()
        NSApp.activate()
        openSettingsWindow()
    }

    func quit() { NSApp.terminate(nil) }

    // MARK: helpers

    func name(_ id: String) -> String {
        displayNames(accounts)[id] ?? "계정 \(id.prefix(8))"
    }

    /// Runs the spinner's timer only while the item is turning, so an idle app never redraws it.
    private func syncSpinner() {
        if menuBar == .switching {
            guard spinnerTimer == nil else { return }
            spinnerFrame = 0
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.spinnerFrame = ((self?.spinnerFrame ?? 0) + 1) % MenuBarImage.spinnerFrameCount }
            }
            // Common modes keep it turning while an alert's modal loop runs.
            RunLoop.main.add(timer, forMode: .common)
            spinnerTimer = timer
        } else {
            spinnerTimer?.invalidate()
            spinnerTimer = nil
        }
    }

    /// Shows an alert from the run loop rather than from the main queue, then hands over the button chosen.
    /// An alert run inside a main-queue block (a Task, `DispatchQueue.main.async`) keeps every other main-actor task
    /// from running until someone clicks: on an unattended Mac that would stop the automatic switch and every
    /// `rota` command. Run from a run-loop block, the main queue keeps draining under the alert.
    func present(_ content: AlertContent, then: (@MainActor @Sendable (Int) -> Void)? = nil) {
        alertsOpen += 1
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.alertsOpen -= 1
                let choice = self.show(content)
                then?(choice)
            }
        }
    }

    /// Shows an alert and returns the index of the button chosen. Only for event handlers (a click); elsewhere use
    /// `present`.
    @discardableResult
    func show(_ content: AlertContent) -> Int {
        let alert = NSAlert()
        alert.icon = AppIcon.image(size: 128)
        alert.messageText = content.title
        alert.informativeText = content.message
        content.buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate()
        alertsOpen += 1
        defer { alertsOpen -= 1 }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    /// Closes the menu bar panel so an alert or a restart of Claude is not hidden behind it.
    func closePanel() {
        NSApp.windows.filter { $0.isVisible && $0.className.contains("MenuBarExtra") }.forEach { $0.orderOut(nil) }
    }
}
