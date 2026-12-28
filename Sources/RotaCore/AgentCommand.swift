import Foundation

// MARK: choosing an account

/// Finds the saved account a command names: a display name, an email, the part of an email before the @, or a unique
/// account id prefix.
public enum AccountMatch: Equatable, Sendable {
    case found(SavedAccount)
    case notFound(candidates: [String])
    case ambiguous(candidates: [String])

    public static func find(_ query: String, in accounts: [SavedAccount]) -> AccountMatch {
        let names = displayNames(accounts)
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        func label(_ account: SavedAccount) -> String {
            "\(names[account.accountId] ?? account.accountId) (\(account.email ?? "이메일 없음"), \(account.accountId))"
        }
        guard !wanted.isEmpty else { return .notFound(candidates: accounts.map(label)) }
        var hits = accounts.filter { names[$0.accountId]?.lowercased() == wanted }
        if hits.isEmpty { hits = accounts.filter { $0.email?.lowercased() == wanted } }
        if hits.isEmpty { hits = accounts.filter { $0.email?.lowercased().split(separator: "@").first.map(String.init) == wanted } }
        if hits.isEmpty, wanted.count >= 4 { hits = accounts.filter { $0.accountId.lowercased().hasPrefix(wanted) } }
        switch hits.count {
        case 1: return .found(hits[0])
        case 0: return .notFound(candidates: accounts.map(label))
        default: return .ambiguous(candidates: hits.map(label))
        }
    }
}

/// The account `switch --best` picks.
public enum BestAccount {
    /// Another account with known usage and no limit at 100%: the lowest Session percent, then the lowest Week percent.
    public static func pick(from accounts: [SavedAccount], current: String?, usage: [String: Usage]) -> SavedAccount? {
        accounts.enumerated()
            .filter { $0.element.accountId != current }
            .compactMap { index, account -> (Int, SavedAccount, Usage)? in
                guard let value = usage[account.accountId], value.session != nil || value.week != nil,
                      value.session?.isAtLimit != true, value.week?.isAtLimit != true else { return nil }
                return (index, account, value)
            }
            .min { a, b in
                (a.2.session?.used ?? 100, a.2.week?.used ?? 100, a.0) < (b.2.session?.used ?? 100, b.2.week?.used ?? 100, b.0)
            }?.1
    }
}

// MARK: switch requests

/// A change asked for on the command line, carried out by the menu bar app: a switch, the RC folder list, or the
/// automatic switch (docs/decisions/agent-cli.md).
public struct ControlRequest: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable {
        case switchAccount = "switch", rcOn, rcOff, rcRemove, autoOn, autoOff
    }
    public var action: Action
    public var accountId: String
    public var force: Bool
    /// The command was run by an agent inside Claude Desktop, which the switch would stop.
    public var insideDesktop: Bool
    /// For `rcOn`, `rcOff` and `rcRemove`: the folder's absolute path.
    public var folder: String?
    /// For `rcOn`: write the folder's trust in Claude Code's config first (`--trust`).
    public var trust: Bool

    public init(accountId: String, force: Bool = false, insideDesktop: Bool = false) {
        self.action = .switchAccount; self.accountId = accountId; self.force = force; self.insideDesktop = insideDesktop
        self.trust = false
    }

    public static func rc(_ on: Bool, folder: String, trust: Bool = false) -> ControlRequest {
        var request = ControlRequest(accountId: "")
        request.action = on ? .rcOn : .rcOff
        request.folder = folder
        request.trust = trust
        return request
    }

    public static func rcRemove(folder: String) -> ControlRequest {
        var request = ControlRequest(accountId: "")
        request.action = .rcRemove
        request.folder = folder
        return request
    }

    public static func auto(_ on: Bool) -> ControlRequest {
        var request = ControlRequest(accountId: "")
        request.action = on ? .autoOn : .autoOff
        return request
    }

    enum CodingKeys: String, CodingKey { case action, accountId, force, insideDesktop, folder, trust }

    // A request without an action is a switch, as every request was before rota-keeper.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        action = try values.decodeIfPresent(Action.self, forKey: .action) ?? .switchAccount
        accountId = try values.decodeIfPresent(String.self, forKey: .accountId) ?? ""
        force = try values.decodeIfPresent(Bool.self, forKey: .force) ?? false
        insideDesktop = try values.decodeIfPresent(Bool.self, forKey: .insideDesktop) ?? false
        folder = try values.decodeIfPresent(String.self, forKey: .folder)
        trust = try values.decodeIfPresent(Bool.self, forKey: .trust) ?? false
    }
}

public enum Refusal: String, Codable, Equatable, Sendable {
    case switching, alreadySignedIn, sessionsWorking, insideDesktop, unknownAccount, loginExpired

    public var message: String {
        switch self {
        case .switching: return "이미 전환하는 중입니다."
        case .alreadySignedIn: return "Claude가 이미 그 계정에 로그인해 있습니다."
        case .sessionsWorking:
            return "Claude의 세션이 2분 안에 일했습니다. 전환하면 Claude가 다시 시작되어 세션이 멈춥니다. 그래도 전환하려면 --force를 붙이세요."
        case .insideDesktop:
            return "이 명령은 Claude 데스크톱 안에서 실행됐습니다. 전환하면 Claude가 다시 시작되어 이 세션과 다른 세션이 멈춥니다. 그래도 전환하려면 --force를 붙이세요."
        case .unknownAccount: return "rota에 저장되지 않은 계정입니다."
        case .loginExpired: return "이 계정의 저장된 로그인이 만료돼 전환하지 않았습니다.\nrota 설정 창에서 이 계정에 다시 로그인해 주세요."
        }
    }
}

/// What the menu bar app checks before it accepts a switch from the command line.
public enum SwitchGate {
    /// `--force` stands in for the confirmation the panel would show; it never overrides a switch in progress or an
    /// expired sign-in, which would restart Claude only to fail.
    public static func refusal(for request: ControlRequest, busy: Bool, current: String?, working: Int, isSaved: Bool,
                               signIn: DesktopSignInState = .ok) -> Refusal? {
        if busy { return .switching }
        if !isSaved { return .unknownAccount }
        if request.accountId == current { return .alreadySignedIn }
        if !signIn.isUsable { return .loginExpired }
        if request.force { return nil }
        if request.insideDesktop { return .insideDesktop }
        if working > 0 { return .sessionsWorking }
        return nil
    }
}

public struct ControlResponse: Codable, Equatable, Sendable {
    public enum Event: String, Codable, Sendable { case accepted, refused, done }
    public var event: Event
    public var refusal: Refusal?
    /// For `done`: nil when Claude confirmed the target account.
    public var error: String?
    /// For `done` of `rc on --trust`: what happened to the folder's trust.
    public var trust: FolderTrust?
    public init(event: Event, refusal: Refusal? = nil, error: String? = nil, trust: FolderTrust? = nil) {
        self.event = event; self.refusal = refusal; self.error = error; self.trust = trust
    }
    public static let accepted = ControlResponse(event: .accepted)
    public static func refused(_ refusal: Refusal) -> ControlResponse { ControlResponse(event: .refused, refusal: refusal) }
    public static func done(error: String?, trust: FolderTrust? = nil) -> ControlResponse {
        ControlResponse(event: .done, error: error, trust: trust)
    }
}

public enum ControlError: Error, Equatable, Sendable {
    /// No menu bar app answered, even after launching it.
    case unreachable
    case timedOut
    case broken(String)
}

// MARK: the command

/// What `status` reports that only the running system can tell.
public struct StatusFacts: Sendable {
    public var claudeRunning: Bool
    public var menuBarAppRunning: Bool
    public var workingSessions: Int
    public var syncPreview: String
    /// Remote Control sessions running on this Mac; a switch hands Claude Desktop the ones it does not list yet.
    public var remoteSessions: [RemoteSession]
    public init(claudeRunning: Bool, menuBarAppRunning: Bool, workingSessions: Int,
                syncPreview: String, remoteSessions: [RemoteSession] = []) {
        self.claudeRunning = claudeRunning; self.menuBarAppRunning = menuBarAppRunning
        self.workingSessions = workingSessions
        self.syncPreview = syncPreview
        self.remoteSessions = remoteSessions
    }
}

public struct AgentContext: Sendable {
    public var claude: ClaudePaths
    public var store: AccountStore
    public var usage: UsageReader
    public var environment: [String: String]
    public var now: @Sendable () -> Date
    public var status: @Sendable () -> StatusFacts
    /// The CLI's account and the saved CLI sign-ins; nil leaves them out.
    public var cli: CLIAccounts?
    /// An account's own login for `rota run`; nil leaves it out.
    public var runSignIn: (@Sendable (SavedAccount) -> RunSignIn)?
    /// Hands a switch to the menu bar app, launching it when needed. With `wait`, returns the final response.
    public var requestSwitch: @Sendable (ControlRequest, _ wait: Bool) async -> Result<ControlResponse, ControlError>
    /// The RC folder list, server states, reopened conversations and the automatic switch; nil leaves them out.
    public var keeper: (@Sendable () -> KeeperFacts)?
    /// Where the command runs, for folders given as relative paths.
    public var workingDirectory: URL

    public init(claude: ClaudePaths, store: AccountStore, usage: UsageReader, environment: [String: String],
                now: @escaping @Sendable () -> Date = { Date() }, status: @escaping @Sendable () -> StatusFacts,
                requestSwitch: @escaping @Sendable (ControlRequest, Bool) async -> Result<ControlResponse, ControlError>,
                cli: CLIAccounts? = nil, runSignIn: (@Sendable (SavedAccount) -> RunSignIn)? = nil, keeper: (@Sendable () -> KeeperFacts)? = nil,
                workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) {
        self.claude = claude; self.store = store; self.usage = usage; self.environment = environment
        self.now = now; self.status = status; self.requestSwitch = requestSwitch; self.cli = cli
        self.runSignIn = runSignIn
        self.keeper = keeper; self.workingDirectory = workingDirectory
    }
}

public struct AgentOutput: Equatable, Sendable {
    public var text: String
    public var code: Int32
    public init(text: String, code: Int32) { self.text = text; self.code = code }
}

/// `rota <command>`: reads run here; a switch is handed to the menu bar app.
public enum AgentCommand {
    public static let names: Set<String> = ["accounts", "status", "usage", "switch", "run", "rc", "auto", "help"]

    public enum Exit {
        public static let success: Int32 = 0, error: Int32 = 1, refused: Int32 = 2, unreachable: Int32 = 3
    }

    public static func run(_ arguments: [String], _ context: AgentContext) async -> AgentOutput {
        var options = Options()
        var words: [String] = []
        for argument in arguments {
            switch argument {
            case "--json": options.json = true
            case "--force": options.force = true
            case "--best": options.best = true
            case "--no-wait": options.noWait = true
            case "--refresh": options.refresh = true
            case "--trust": options.trust = true
            case "-h", "--help": words.insert("help", at: 0)
            default:
                if argument.hasPrefix("--") { return fail("모르는 옵션입니다: \(argument). `\(commandName) help`를 실행해 보세요.", options) }
                words.append(argument)
            }
        }
        let command = words.first ?? "help"
        let rest = words.dropFirst().joined(separator: " ")
        if options.trust && !(command == "rc" && words.dropFirst().first == "on") {
            return fail("--trust는 `\(commandName) rc on <폴더>`에만 붙일 수 있습니다.", options)
        }
        switch command {
        case "help": return options.json ? json(["help": help], code: Exit.success) : AgentOutput(text: help, code: Exit.success)
        case "accounts": return accounts(context, options)
        case "status": return status(context, options)
        case "usage": return await usage(context, options)
        case "switch": return await switchAccount(rest, context, options)
        case "rc": return await remoteControl(Array(words.dropFirst()), context, options)
        case "auto": return await autoSwitch(Array(words.dropFirst()), context, options)
        default: return fail("모르는 명령입니다: \(command). `\(commandName) help`를 실행해 보세요.", options)
        }
    }

    public static let commandName = "rota"

    /// Whether a process started with `arguments` is the command line rather than the menu bar app.
    /// Through the PATH link it always is; the app's own executable is the app only when started with
    /// no arguments or with the ones macOS and Xcode add at launch (`-psn_…`, `-NS…`, `-Apple…`).
    public static func isCommandLine(_ arguments: [String]) -> Bool {
        guard let executable = arguments.first else { return false }
        if URL(fileURLWithPath: executable).lastPathComponent == commandName { return true }
        guard let first = arguments.dropFirst().first else { return false }
        return !["-psn", "-NS", "-Apple"].contains { first.hasPrefix($0) }
    }

    struct Options { var json = false, force = false, best = false, noWait = false, refresh = false, trust = false }

    // MARK: commands

    static func accounts(_ context: AgentContext, _ options: Options) -> AgentOutput {
        let accounts = sortedByName(context.store.all())
        let names = displayNames(accounts)
        let current = ClaudeLog.current(context.claude.log)?.account
        let cli = context.cli?.current().identity
        let cliSignIns = context.cli?.signIns()
        let now = context.now()
        func signIn(_ a: SavedAccount) -> DesktopSignInState { DesktopSignIn.state(of: a, current: current, now: now) }
        func cliSignIn(_ a: SavedAccount) -> CLISignInState? { cliSignIns?.state(of: a.accountId, now: now) }
        let runSignIns = Dictionary(uniqueKeysWithValues: accounts.compactMap { a in
            (try? context.runSignIn?(a).state(now: now)).map { (a.accountId, $0) }
        })
        if options.json {
            return json(["accounts": accounts.map { a -> [String: Any] in
                var row: [String: Any] = ["name": names[a.accountId] ?? a.accountId, "email": a.email ?? NSNull(),
                                          "accountId": a.accountId, "orgId": a.orgId, "signedIn": a.accountId == current,
                                          "desktopSignIn": signInJSON(a, signIn(a))]
                if context.cli != nil {
                    row["cli"] = cli == a.identity
                    row["cliSignInSaved"] = cliSignIns?.saved.contains(a.accountId) ?? false
                }
                if let state = cliSignIn(a) { row["cliSignIn"] = cliSignInJSON(state, endsAt: cliSignIns?.expiries[a.accountId]) }
                if let run = runSignIns[a.accountId] { row["runSignIn"] = cliSignInJSON(run.state, endsAt: run.endsAt) }
                return row
            }], code: Exit.success)
        }
        guard !accounts.isEmpty else { return AgentOutput(text: "저장된 계정이 없습니다.", code: Exit.success) }
        let lines = accounts.map { a in
            let marks = (context.cli != nil && cli == a.identity ? "  [CLI]" : "")
                + (runSignIns[a.accountId].flatMap { CLISignIn.runMark($0.state) }.map { "  [\($0)]" } ?? "")
            return "\(a.accountId == current ? "●" : " ") \(names[a.accountId] ?? a.accountId)  \(a.email ?? "-")  \(a.accountId)\(marks)"
                + signInMarks(signIn(a), cliSignIn(a))
        }
        let legend = context.cli == nil ? "● Claude 데스크톱이 로그인한 계정"
            : "● Claude 데스크톱이 로그인한 계정  [CLI] Claude Code CLI가 로그인한 계정. 전환은 CLI 로그인이 있는 계정으로만 CLI를 옮깁니다."
        return AgentOutput(text: (lines + ["", legend]).joined(separator: "\n"), code: Exit.success)
    }

    static func status(_ context: AgentContext, _ options: Options) -> AgentOutput {
        let facts = context.status()
        let accounts = context.store.all()
        let names = displayNames(accounts)
        let current = ClaudeLog.current(context.claude.log)
        let signedIn = current.map { names[$0.account] ?? "저장하지 않은 계정 \($0.account.prefix(8))" }
        let cliState = context.cli?.current()
        let cliSignIns = context.cli?.signIns()
        let cliSaved = cliSignIns?.saved ?? []
        let cliText: String? = cliState.map {
            switch $0 {
            case .signedOut: return "로그아웃됨"
            case .account(let id):
                if let account = accounts.first(where: { $0.identity == id }) { return names[account.accountId] ?? account.accountId }
                return "저장하지 않은 계정 \(id.account.prefix(8))"
            }
        }
        var cliJSON: Any = NSNull()
        if let cliState {
            var object: [String: Any] = ["signedIn": cliState != .signedOut, "accountsWithSignIn": Array(cliSaved).sorted()]
            if let id = cliState.identity { object["accountId"] = id.account; object["name"] = cliText ?? NSNull() }
            cliJSON = object
        }
        let now = context.now()
        let keeper = keeperReport(context, accounts: accounts, current: current?.account,
                                  cliSaved: cliSignIns?.usable(now: now) ?? [], facts: facts)
        func signIn(_ a: SavedAccount) -> DesktopSignInState { DesktopSignIn.state(of: a, current: current?.account, now: now) }
        func cliSignIn(_ a: SavedAccount) -> CLISignInState? { cliSignIns?.state(of: a.accountId, now: now) }
        if options.json {
            var body: [String: Any] = [
                "cli": cliJSON,
                "claudeRunning": facts.claudeRunning,
                "menuBarAppRunning": facts.menuBarAppRunning,
                "signedIn": current.map { ["name": signedIn ?? "", "accountId": $0.account, "saved": names[$0.account] != nil] as [String: Any] } ?? NSNull(),
                "savedAccounts": accounts.count,
                "desktopSignIns": sortedByName(accounts).map { a -> [String: Any] in
                    signInJSON(a, signIn(a)).merging(["name": names[a.accountId] ?? a.accountId, "accountId": a.accountId]) { $1 }
                },
                "workingSessions": facts.workingSessions,
                "remoteControlSessions": facts.remoteSessions.map {
                    ["title": $0.title, "sessionId": $0.sessionId, "folder": $0.folder,
                     "openElsewhere": $0.openElsewhere] as [String: Any]
                },
                "syncPreview": facts.syncPreview,
            ]
            if let cliSignIns {
                body["cliSignIns"] = sortedByName(accounts).map { a -> [String: Any] in
                    cliSignInJSON(cliSignIns.state(of: a.accountId, now: now), endsAt: cliSignIns.expiries[a.accountId])
                        .merging(["name": names[a.accountId] ?? a.accountId, "accountId": a.accountId]) { $1 }
                }
            }
            if let keeper { body["autoSwitch"] = keeper.autoSwitch; body["remoteControl"] = keeper.remoteControl }
            return json(body, code: Exit.success)
        }
        func yes(_ on: Bool) -> String { on ? "예" : "아니요" }
        var lines = ["Claude 실행 중: \(yes(facts.claudeRunning))",
                     "메뉴 막대 앱 실행 중: \(yes(facts.menuBarAppRunning))",
                     "로그인한 계정: \(signedIn ?? "없음")"]
        if let cliText { lines.append("CLI: \(cliText)") }
        lines.append("저장된 계정 \(accounts.count)개:")
        lines += accounts.map {
            "  \($0.accountId == current?.account ? "●" : " ") \(names[$0.accountId] ?? $0.accountId)" + signInMarks(signIn($0), cliSignIn($0))
        }
        lines += ["2분 안에 일한 세션: \(facts.workingSessions)개",
                  "지금 전환하면 맞출 세션: \(facts.syncPreview)"]
        if !facts.remoteSessions.isEmpty {
            lines.append("돌고 있는 Remote Control 세션 \(facts.remoteSessions.count)개. 전환하면 Claude 데스크톱에 아직 없는 세션을 엽니다:")
            lines += facts.remoteSessions.map { "  \($0.title)\($0.openElsewhere ? "  (다른 프로그램에서도 열려 있음)" : "")" }
        }
        lines += keeper?.lines ?? []
        return AgentOutput(text: lines.joined(separator: "\n"), code: Exit.success)
    }

    static func usage(_ context: AgentContext, _ options: Options) async -> AgentOutput {
        let accounts = context.store.all()
        let names = displayNames(accounts)
        let now = context.now()
        let results = await context.usage.read(accounts, current: ClaudeLog.current(context.claude.log)?.account,
                                               refresh: options.refresh, now: now)
        if options.json {
            func bucket(_ b: Usage.Bucket?) -> Any {
                guard let b else { return NSNull() }
                return ["used": b.used, "atLimit": b.isAtLimit, "resetsAt": b.resetsAt.map(iso) ?? NSNull()] as [String: Any]
            }
            return json(["accounts": accounts.map { a -> [String: Any] in
                var row: [String: Any] = ["name": names[a.accountId] ?? a.accountId, "accountId": a.accountId]
                switch results[a.accountId] {
                case .success(let snapshot)?:
                    row["session"] = bucket(snapshot.usage.session); row["week"] = bucket(snapshot.usage.week)
                    row["fetchedAt"] = iso(snapshot.fetchedAt); row["error"] = NSNull()
                case .failure(let failure)?:
                    row["session"] = NSNull(); row["week"] = NSNull(); row["fetchedAt"] = NSNull(); row["error"] = failure.reason
                case nil:
                    row["session"] = NSNull(); row["week"] = NSNull(); row["fetchedAt"] = NSNull(); row["error"] = "가져오지 않았습니다."
                }
                return row
            }], code: Exit.success)
        }
        guard !accounts.isEmpty else { return AgentOutput(text: "저장된 계정이 없습니다.", code: Exit.success) }
        func text(_ label: String, _ b: Usage.Bucket?) -> String {
            guard let b else { return "\(label) —" }
            let reset = b.isAtLimit ? b.resetsAt.map { " (\(UsageText.until($0, from: now)) 뒤 초기화)" } ?? "" : ""
            return "\(label) \(UsageText.percent(b.used))\(reset)"
        }
        let lines = accounts.map { a -> String in
            let name = names[a.accountId] ?? a.accountId
            switch results[a.accountId] {
            case .success(let s)?:
                return "\(name): \(text("5H", s.usage.session)) · \(text("WK", s.usage.week)) · \(UsageText.format(s.fetchedAt, "HH:mm:ss", timeZone: .current)) 기준"
            case .failure(let failure)?: return "\(name): — \(failure.reason)"
            case nil: return "\(name): —"
            }
        }
        return AgentOutput(text: lines.joined(separator: "\n"), code: Exit.success)
    }

    static func switchAccount(_ query: String, _ context: AgentContext, _ options: Options) async -> AgentOutput {
        let accounts = context.store.all()
        let names = displayNames(accounts)
        let target: SavedAccount
        if options.best {
            guard query.isEmpty else { return fail("계정과 --best 가운데 하나만 주세요.", options) }
            let current = ClaudeLog.current(context.claude.log)?.account
            let results = await context.usage.read(accounts, current: current, refresh: false, now: context.now())
            let known = results.compactMapValues { try? $0.get().usage }
            // An account whose CLI sign-in has ended is passed over, as the automatic switch does.
            let cliSignIns = context.cli?.signIns()
            let usable = DesktopSignIn.usable(accounts, current: current, now: context.now()).filter { a in
                if case .expired? = cliSignIns?.state(of: a.accountId, now: context.now()) { return false }
                return true
            }
            guard let best = BestAccount.pick(from: usable, current: current, usage: known) else {
                return refused("여유 있는 다른 계정이 없습니다. 모두 한도에 닿았거나 사용량을 가져오지 못했습니다.",
                               refusal: nil, options)
            }
            target = best
        } else {
            guard !query.isEmpty else { return fail("계정을 적거나 --best를 붙이세요. `\(commandName) accounts`로 계정 목록을 볼 수 있습니다.", options) }
            switch AccountMatch.find(query, in: accounts) {
            case .found(let account): target = account
            case .notFound(let candidates):
                return fail("\"\(query)\"에 맞는 저장된 계정이 없습니다.", options, candidates: candidates)
            case .ambiguous(let candidates):
                return fail("\"\(query)\"에 맞는 저장된 계정이 여럿입니다.", options, candidates: candidates)
            }
        }

        let name = names[target.accountId] ?? target.accountId
        let account: [String: Any] = ["name": name, "accountId": target.accountId]
        // An expired sign-in is refused here, before the menu bar app quits Claude; `--force` does not pass it.
        let signIn = DesktopSignIn.state(of: target, current: ClaudeLog.current(context.claude.log)?.account, now: context.now())
        func expiredRefusal() -> AgentOutput {
            let message = DesktopSignIn.refusalMessage(name: name, signIn) ?? Refusal.loginExpired.message
            var body: [String: Any] = ["result": "refused", "account": account, "message": message, "refusal": Refusal.loginExpired.rawValue]
            body["expiredAt"] = signIn.unusableSince.map(iso) ?? NSNull()
            return options.json ? json(body, code: Exit.refused) : AgentOutput(text: message, code: Exit.refused)
        }
        if !signIn.isUsable { return expiredRefusal() }
        // A CLI sign-in that has ended is not put in the CLI: say where the CLI stays and where to sign in again.
        var cliStayed: [String] = []
        if let cliAccounts = context.cli, case .expired(let at) = cliAccounts.signIns().state(of: target.accountId, now: context.now()),
           let cliNow = cliAccounts.current().identity, cliNow != target.identity {
            let stays = accounts.first { $0.identity == cliNow }.map { names[$0.accountId] ?? $0.accountId } ?? "저장하지 않은 계정 \(cliNow.account.prefix(8))"
            cliStayed = ["CLI 로그인이 \(UsageText.day(at))에 만료돼 CLI는 \(stays)에 남았습니다.",
                         "rota 메뉴의 로그인 필요에서 이 계정의 CLI에 다시 로그인해 주세요."]
        }
        let request = ControlRequest(accountId: target.accountId, force: options.force,
                                     insideDesktop: context.environment["CLAUDE_CODE_ENTRYPOINT"] == "claude-desktop")
        func out(_ result: String, _ message: String, _ code: Int32, _ extra: [String: Any] = [:]) -> AgentOutput {
            options.json ? json(["result": result, "account": account, "message": message].merging(extra) { $1 }, code: code)
                         : AgentOutput(text: message, code: code)
        }
        switch await context.requestSwitch(request, !options.noWait) {
        case .success(let response):
            switch response.event {
            case .accepted:
                return out("accepted", "메뉴 막대 앱이 \(name) 계정으로 전환을 시작했습니다.", Exit.success)
            case .refused:
                let refusal = response.refusal ?? .switching
                if refusal == .loginExpired { return expiredRefusal() }
                return out("refused", refusal.message, Exit.refused, ["refusal": refusal.rawValue])
            case .done:
                if let error = response.error {
                    return out("failed", "\(name) 계정으로 전환하지 못했습니다: \(error)", Exit.error, ["error": error])
                }
                return out("switched", (["\(name) 계정으로 전환했습니다."] + cliStayed).joined(separator: "\n"), Exit.success)
            }
        case .failure(.unreachable):
            return out("unreachable", "rota 메뉴 막대 앱에 닿지 못했거나 켜지 못했습니다.", Exit.unreachable)
        case .failure(.timedOut):
            return out("timedOut", "메뉴 막대 앱이 아직 전환을 끝내지 않았습니다. 계속 진행 중일 수 있으니 `\(commandName) status`로 확인하세요.", Exit.error)
        case .failure(.broken(let message)):
            return out("failed", message, Exit.error)
        }
    }

    // MARK: output

    static func fail(_ message: String, _ options: Options, candidates: [String] = []) -> AgentOutput {
        if options.json {
            var body: [String: Any] = ["error": message]
            if !candidates.isEmpty { body["candidates"] = candidates }
            return json(body, code: Exit.error)
        }
        let list = candidates.isEmpty ? "" : "\n저장된 계정:\n" + candidates.map { "  \($0)" }.joined(separator: "\n")
        return AgentOutput(text: message + list, code: Exit.error)
    }

    static func refused(_ message: String, refusal: Refusal?, _ options: Options) -> AgentOutput {
        options.json ? json(["result": "refused", "message": message, "refusal": refusal?.rawValue ?? NSNull()], code: Exit.refused)
                     : AgentOutput(text: message, code: Exit.refused)
    }

    static func json(_ object: [String: Any], code: Int32) -> AgentOutput {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return AgentOutput(text: String(decoding: data, as: UTF8.self), code: code)
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    /// The marks after an account's line, Desktop first: "  데스크톱 로그인 만료 (12월 7일) · CLI 로그인 없음"; empty when both are fine.
    static func signInMarks(_ desktop: DesktopSignInState, _ cli: CLISignInState?) -> String {
        let marks = [DesktopSignIn.mark(desktop), cli.flatMap { CLISignIn.mark($0) }].compactMap { $0 }
        return marks.isEmpty ? "" : "  " + marks.joined(separator: " · ")
    }

    /// `state` (ok, expiring, expired, missing) and `expiresAt`, the sign-in's end whatever its state.
    static func cliSignInJSON(_ state: CLISignInState, endsAt: Date?) -> [String: Any] {
        var body: [String: Any] = ["state": state.code, "expiresAt": endsAt.map(iso) ?? NSNull()]
        if case .expiring(_, let days) = state { body["daysLeft"] = days }
        return body
    }

    /// `state` (ok, expiring, expired, rejected), `expiresAt`, and `rejectedAt` for a rejected sign-in.
    static func signInJSON(_ account: SavedAccount, _ state: DesktopSignInState) -> [String: Any] {
        var body: [String: Any] = ["state": state.code, "expiresAt": DesktopSignIn.expiresAt(account.signIn).map(iso) ?? NSNull()]
        if case .rejected(let at) = state { body["rejectedAt"] = iso(at) }
        if case .expiring(_, let days) = state { body["daysLeft"] = days }
        return body
    }

    static let help = """
    \(commandName): rota에 저장한 Claude 계정을 보고 전환하고, Remote Control 서버와 자동 전환을 다룹니다.

    명령:
      accounts             저장된 계정을 패널 순서대로 보입니다. Claude 데스크톱이 로그인한 계정에 ●가 붙고,
                           데스크톱이나 CLI 로그인이 7일 안에 만료되거나 만료됐거나 없는 계정에 그 상태가 붙습니다.
      status               Claude와 메뉴 막대 앱이 도는지, 로그인한 계정, 일하는 세션, 전환하면 맞출 세션,
                           이 맥에서 도는 Remote Control 세션, 자동 전환과 다음 순번, 마지막 자동 전환과
                           전환하지 않는 이유, RC 폴더마다 서버 상태와 계정, 이어 붙인 대화를 보입니다.
      usage [--refresh]    계정마다 5H(5시간)와 WK(주간) 사용률. 2분 안에 가져온 값은 다시 쓰고,
                           --refresh를 붙이면 새로 가져옵니다.
      switch <계정>        Claude 데스크톱과 Claude Code CLI를 그 계정으로 전환합니다. 계정은 이름, 이메일,
                           이메일의 @ 앞부분, 계정 ID 앞부분으로 적습니다.
      switch --best        한도에 닿지 않고 로그인이 만료되지 않은 다른 계정 가운데 5H 사용률이 가장 낮은
                           계정으로 전환합니다.
      run <계정> -- <명령>  명령 하나를 돌리고, 그 안에서 불리는 claude만 그 계정의 실행용 로그인으로 돌립니다.
                           이 맥의 CLI 로그인과 Claude 데스크톱은 그대로입니다. 토큰이 많이 드는 일을 다른 계정의
                           한도로 보낼 때 씁니다. 입력, 출력, 종료 코드는 그 명령의 것입니다.
      run <계정> --login   그 계정의 실행용 로그인을 브라우저에서 받습니다. 30일쯤에 끝나면 다시 합니다.
      rc list              RC 폴더 목록과 폴더마다 Remote Control 서버 상태를 보입니다.
      rc on <폴더>         폴더를 켭니다. 목록에 없으면 넣습니다. rota가 그 폴더의 Remote Control 서버를 띄우고
                           지킵니다. 새 폴더는 경로로 적고, git 저장소여야 합니다. 목록의 폴더는 이름으로도 됩니다.
      rc on <폴더> --trust 서버를 띄우기 전에 그 폴더의 폴더 신뢰를 Claude Code 설정(~/.claude.json)에 적어,
                           처음 켜는 폴더도 "확인 필요"에 멈추지 않고 뜨게 합니다. Claude Code와 같은 잠금을
                           지키고 그 폴더의 값 하나만 바꿉니다. 이미 신뢰한 폴더면 쓰지 않습니다.
      rc off <폴더>        폴더를 끄고 rota가 띄운 서버를 멈춥니다. 폴더는 목록에 남습니다.
      rc remove <폴더>     폴더를 목록에서 빼고 rota가 띄운 서버를 멈춥니다.
      auto on|off          이 맥의 자동 전환을 켜고 끕니다. 켜 두면 지금 계정의 5H나 WK가 100%일 때
                           CLI 로그인이 저장된 다음 순번 계정으로 스스로 넘어갑니다.
      help                 이 안내.

    옵션:
      --json               run을 뺀 모든 명령의 출력을 기계가 읽는 JSON으로 냅니다.
      --force              2분 안에 Claude 세션이 일했거나 이 명령이 Claude 데스크톱 안에서 실행됐어도 전환합니다.
                           로그인이 만료된 계정은 넘기지 않습니다.
      --no-wait            결과를 기다리지 않고 메뉴 막대 앱이 전환을 받으면 바로 돌아옵니다.
      --trust              rc on에만 붙습니다. 위의 `rc on <폴더> --trust`를 보세요.

    run은 이렇게 합니다:
      실행용 로그인이 없거나 만료됐으면 명령을 시작하지 않고 거절합니다(종료 코드 2). CLI 로그인을 대신 쓰지
      않습니다. 명령을 찾지 못하면 127입니다. 이 셸의 CLAUDE*와 ANTHROPIC* 변수는 넘기지 않습니다. 필요하면
      `rota run <계정> -- env 이름=값 <명령>`으로 줍니다. claude를 절대 경로로 부르면서 환경 변수를 지우는
      프로그램에는 계정이 닿지 않습니다. --json은 붙지 않습니다.

    전환은 이렇게 합니다:
      메뉴 막대 앱이 합니다. 꺼져 있으면 먼저 켭니다. Claude를 닫고, Code 세션을 맞추고, 계정의 로그인을
      넣고, Claude를 다시 엽니다. 그 계정의 CLI 로그인이 저장돼 있으면 CLI도 따라갑니다. 1분 반쯤 걸리고,
      이 명령을 멈춰도 끝까지 합니다. 사용자는 메뉴 막대의 도는 아이콘과 실패 알림을 봅니다.
      이미 전환 중이거나, 이미 그 계정이거나, 그 계정의 저장된 데스크톱 로그인이 만료됐거나(Claude가 받지
      않은 로그인도 같습니다), 2분 안에 Claude 세션이 일했거나, 이 명령이 Claude 데스크톱 안에서
      실행됐으면(다시 시작이 이 세션과 다른 세션을 멈추므로) 전환을 거절합니다(종료 코드 2).
      --force는 마지막 두 가지만 넘깁니다. 만료된 계정은 설정 창에서 다시 로그인하면 풀립니다.

    종료 코드:
      0  성공             1  오류나 실패한 전환
      2  거절             3  메뉴 막대 앱에 닿지 못했거나 켜지 못함

    전환, RC 폴더 목록, 자동 전환을 바꾸는 명령은 메뉴 막대 앱이 하고, 읽는 명령은 앱이 꺼져 있어도 됩니다.

    에이전트용 스킬:
      설정 창의 "명령줄 도구 설치"가 이 명령과 함께 Claude Code 스킬 ~/.claude/skills/rota를 깝니다. 스킬은
      에이전트가 사람의 말을 이 명령으로 옮기게 합니다. 계정 추가와 삭제, 로그인과 로그아웃, 한도 초기화,
      `claude remote-control`이나 tmux로 서버 띄우기, Claude Code의 질문 화면에 답하기, 로그인 정보 읽기는
      하지 않고 설정 창이나 맥 앞에서 하라고 알립니다.

    계정 추가와 빼기는 설정 창에서 합니다. 어떤 출력에도 로그인 정보가 없습니다.
    """
}

// MARK: usage for the command

public struct UsageSnapshot: Codable, Equatable, Sendable {
    public var usage: Usage
    public var fetchedAt: Date
    public init(usage: Usage, fetchedAt: Date) { self.usage = usage; self.fetchedAt = fetchedAt }
}

/// Usage last fetched for each account, shared by the menu bar app and the command. Holds no credentials.
public final class UsageCache: @unchecked Sendable {
    public let file: URL
    private let lock = NSLock()
    public init(file: URL) { self.file = file }

    public func load() -> [String: UsageSnapshot] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    public func store(_ accountId: String, _ snapshot: UsageSnapshot) {
        lock.lock(); defer { lock.unlock() }
        var all = read()
        all[accountId] = snapshot
        if let data = try? JSONEncoder().encode(all) { try? writePrivate(data, to: file) }
    }

    private func read() -> [String: UsageSnapshot] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: UsageSnapshot].self, from: data)) ?? [:]
    }
}

/// Usage for the command: values fetched in the last 2 minutes are reused.
public struct UsageReader: Sendable {
    public let cache: UsageCache
    public let client: UsageClient
    public let claude: ClaudePaths
    public init(cache: UsageCache, client: UsageClient, claude: ClaudePaths) {
        self.cache = cache; self.client = client; self.claude = claude
    }

    /// The signed-in account uses Claude's live cookies, the others their saved copies, as in the panel.
    public func read(_ accounts: [SavedAccount], current: String?, refresh: Bool, now: Date) async -> [String: Result<UsageSnapshot, UsageFailure>] {
        let cached = cache.load()
        var results: [String: Result<UsageSnapshot, UsageFailure>] = [:]
        var due: [SavedAccount] = []
        for account in accounts {
            if !refresh, let snapshot = cached[account.accountId],
               (0..<UsageSchedule.interval).contains(now.timeIntervalSince(snapshot.fetchedAt)) {
                results[account.accountId] = .success(snapshot)
            } else {
                due.append(account)
            }
        }
        let live = due.contains { $0.accountId == current } ? try? SignInStore.read(claude) : nil
        let fetched = await withTaskGroup(of: (String, Result<Usage, UsageFailure>).self) { group in
            for account in due {
                let signIn = account.accountId == current ? (live ?? account.signIn) : account.signIn
                group.addTask { (account.accountId, await client.usage(orgId: account.orgId, signIn: signIn)) }
            }
            var all: [(String, Result<Usage, UsageFailure>)] = []
            for await item in group { all.append(item) }
            return all
        }
        for (id, result) in fetched {
            switch result {
            case .success(let usage):
                let snapshot = UsageSnapshot(usage: usage, fetchedAt: now)
                cache.store(id, snapshot)
                results[id] = .success(snapshot)
            case .failure(let failure):
                results[id] = .failure(failure)
            }
        }
        return results
    }
}
