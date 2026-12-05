import Foundation

/// What `status` and `rc list` report from rota-keeper, read from the files the menu bar app keeps.
public struct KeeperFacts: Sendable {
    public var folders: [RCServerView]
    /// The git repositories under `~/code` that are not on the list.
    public var candidates: [URL]
    public var carried: [CarriedSession]
    public var state: KeeperState
    /// Conversations written in the last two minutes, which hold an automatic switch back.
    public var recentConversations: Int
    public init(folders: [RCServerView], candidates: [URL], carried: [CarriedSession], state: KeeperState, recentConversations: Int = 0) {
        self.folders = folders; self.candidates = candidates; self.carried = carried; self.state = state
        self.recentConversations = recentConversations
    }
}

extension AgentCommand {
    struct KeeperReport {
        var autoSwitch: [String: Any]
        var remoteControl: [String: Any]
        var lines: [String]
    }

    /// The automatic switch, the RC folders and the reopened conversations, for `status`.
    static func keeperReport(_ context: AgentContext, accounts: [SavedAccount], current: String?, cliSaved: Set<String>,
                             facts: StatusFacts) -> KeeperReport? {
        guard let keeper = context.keeper?() else { return nil }
        let names = displayNames(accounts)
        let now = context.now()
        let state = keeper.state
        let usage = context.usage.cache.load().mapValues { UsageReading(usage: $0.usage, readAt: $0.fetchedAt) }
        let next = NextInLine.pick(from: accounts, current: current, usage: usage, cliSaved: cliSaved)
        let decision = AutoSwitchRules().decide(state: state, now: now, current: current, accounts: accounts, usage: usage,
                                                cliSaved: cliSaved, working: max(facts.workingSessions, keeper.recentConversations),
                                                busy: false, batonRunning: facts.batonRunning)
        func account(_ id: String?) -> Any {
            guard let id else { return NSNull() }
            return ["name": names[id] ?? "저장하지 않은 계정 \(id.prefix(8))", "accountId": id]
        }
        func name(_ id: String) -> String { names[id] ?? "저장하지 않은 계정 \(id.prefix(8))" }
        func when(_ date: Date) -> String { UsageText.format(date, "M월 d일 HH:mm", timeZone: .current) }

        var auto: [String: Any] = [
            "enabled": state.autoSwitch,
            "next": account(next?.accountId),
            "decision": decision.code,
            "notSwitchingReason": decision.explanation(names: names) ?? NSNull(),
            "waitingSince": state.waitingSince.map(iso) ?? NSNull(),
            "pausedUntil": state.pausedUntil.flatMap { $0 > now ? iso($0) : nil } ?? NSNull(),
        ]
        auto["lastSwitch"] = state.lastSwitch.map { event -> Any in
            ["at": iso(event.at), "from": account(event.from), "to": account(event.to), "reason": event.reason.text,
             "reasonCode": event.reason.rawValue, "carriedConversations": event.carried] as [String: Any]
        } ?? NSNull()
        auto["lastFailure"] = state.lastFailure.map { failure -> Any in
            ["at": iso(failure.at), "from": account(failure.from), "to": account(failure.to), "reason": failure.reason.text,
             "message": failure.message, "putBack": failure.putBack] as [String: Any]
        } ?? NSNull()

        let folders = keeper.folders.map { folderJSON($0, names: names) }
        let carried = keeper.carried.map {
            ["title": $0.displayTitle, "sessionId": $0.sessionId, "folder": $0.folder, "account": account($0.account)] as [String: Any]
        }
        let remote: [String: Any] = ["folders": folders, "carriedConversations": carried]

        var lines = ["자동 전환: \(state.autoSwitch ? "켜짐" : "꺼짐")"]
        if state.autoSwitch {
            lines.append("  다음 순번: \(next.map { name($0.accountId) } ?? "없음")")
            if let reason = decision.explanation(names: names) { lines.append("  전환하지 않는 이유: \(reason)") }
        }
        if let event = state.lastSwitch {
            let carriedText = event.carried > 0 ? ", 이어 붙인 대화 \(event.carried)개" : ""
            lines.append("  마지막 자동 전환: \(when(event.at)) · \(name(event.from)) → \(name(event.to)) (\(event.reason.text))\(carriedText)")
        }
        if let failure = state.lastFailure {
            lines.append("  마지막 자동 전환 실패: \(when(failure.at)) · \(name(failure.from)) → \(name(failure.to)): \(failure.message)"
                         + (failure.putBack ? " \(name(failure.from)) 계정으로 되돌렸습니다." : ""))
        }
        lines += folderLines(keeper.folders, names: names)
        if !keeper.carried.isEmpty {
            lines.append("이어 붙인 대화 \(keeper.carried.count)개:")
            lines += keeper.carried.map { "  \($0.displayTitle)\($0.account.map { " · \(name($0))" } ?? "")" }
        }
        return KeeperReport(autoSwitch: auto, remoteControl: remote, lines: lines)
    }

    static func folderJSON(_ view: RCServerView, names: [String: String]) -> [String: Any] {
        var row: [String: Any] = ["name": view.folder.name, "path": view.folder.path, "state": view.state.code,
                                  "stateText": view.state.text(), "hint": view.state.hint ?? NSNull(), "note": view.note ?? NSNull()]
        row["account"] = view.account.map { ["name": names[$0] ?? "저장하지 않은 계정 \($0.prefix(8))", "accountId": $0] as [String: Any] } ?? NSNull()
        if case .restarting(let at) = view.state { row["nextAttemptAt"] = iso(at) }
        return row
    }

    static func folderLines(_ folders: [RCServerView], names: [String: String]) -> [String] {
        guard !folders.isEmpty else { return ["RC 폴더 목록: 비어 있습니다."] }
        var lines = ["RC 폴더 \(folders.count)개:"]
        for view in folders {
            var line = "  \(view.folder.name)  \(view.state.text())"
            if view.state == .running || view.state == .starting, let account = view.account {
                line += " · \(names[account] ?? "저장하지 않은 계정 \(account.prefix(8))")"
            }
            if let hint = view.state.hint { line += " · \(hint)" }
            if let note = view.note { line += " · \(note)" }
            line += "  (\(Paths.tilde(view.folder.path)))"
            lines.append(line)
        }
        return lines
    }

    // MARK: rota rc

    static func remoteControl(_ words: [String], _ context: AgentContext, _ options: Options) async -> AgentOutput {
        guard let facts = context.keeper?() else { return fail("RC 폴더 목록을 읽지 못했습니다.", options) }
        let sub = words.first ?? "list"
        let query = words.dropFirst().joined(separator: " ")
        switch sub {
        case "list":
            let names = displayNames(context.store.all())
            if options.json {
                return json(["folders": facts.folders.map { folderJSON($0, names: names) },
                             "otherRepositories": facts.candidates.map { ["name": $0.lastPathComponent, "path": $0.path] }],
                            code: Exit.success)
            }
            var lines = folderLines(facts.folders, names: names)
            if !facts.candidates.isEmpty {
                lines.append("~/code의 다른 저장소 \(facts.candidates.count)개: \(facts.candidates.map(\.lastPathComponent).joined(separator: ", "))")
            }
            return AgentOutput(text: lines.joined(separator: "\n"), code: Exit.success)
        case "on":
            guard !query.isEmpty else { return fail("켤 폴더를 적어 주세요. 예: `\(commandName) rc on dearly`", options) }
            let folder = Paths.canonical(RCFolderQuery.resolve(query, codeRoot: context.codeRoot, workingDirectory: context.workingDirectory))
            let name = URL(fileURLWithPath: folder).lastPathComponent
            return await send(.rc(true, folder: folder), context, options, folder: folder,
                              success: "\(name)을(를) RC 폴더 목록에 넣었습니다. 1분 안에 서버가 뜹니다. `\(commandName) rc list`로 상태를 볼 수 있습니다.")
        case "off":
            guard !query.isEmpty else { return fail("끌 폴더를 적어 주세요. 예: `\(commandName) rc off dearly`", options) }
            guard let folder = RCFolderQuery.onList(query, facts.folders.map(\.folder), codeRoot: context.codeRoot,
                                                    workingDirectory: context.workingDirectory) else {
                return fail("RC 폴더 목록에 \"\(query)\"이(가) 없습니다. `\(commandName) rc list`로 목록을 볼 수 있습니다.", options)
            }
            return await send(.rc(false, folder: folder.path), context, options, folder: folder.path,
                              success: "\(folder.name)을(를) RC 폴더 목록에서 뺐습니다. rota가 띄운 서버를 멈춥니다.")
        default:
            return fail("모르는 rc 명령입니다: \(sub). `\(commandName) rc list|on <폴더>|off <폴더>`를 쓰세요.", options)
        }
    }

    // MARK: rota auto

    static func autoSwitch(_ words: [String], _ context: AgentContext, _ options: Options) async -> AgentOutput {
        switch words.first {
        case "on": return await send(.auto(true), context, options, success: "자동 전환을 켰습니다. 지금 계정의 5H나 WK가 100%가 되면 다음 순번 계정으로 넘어갑니다.")
        case "off": return await send(.auto(false), context, options, success: "자동 전환을 껐습니다.")
        default: return fail("`\(commandName) auto on` 또는 `\(commandName) auto off`를 쓰세요.", options)
        }
    }

    /// Hands a change to the menu bar app and waits for its answer.
    private static func send(_ request: ControlRequest, _ context: AgentContext, _ options: Options, folder: String? = nil,
                             success: String) async -> AgentOutput {
        func out(_ result: String, _ message: String, _ code: Int32) -> AgentOutput {
            var body: [String: Any] = ["result": result, "message": message]
            if let folder { body["folder"] = folder }
            return options.json ? json(body, code: code) : AgentOutput(text: message, code: code)
        }
        switch await context.requestSwitch(request, true) {
        case .success(let response):
            if response.event == .refused { return out("refused", (response.refusal ?? .switching).message, Exit.refused) }
            if let error = response.error { return out("failed", error, Exit.error) }
            return out("done", success, Exit.success)
        case .failure(.unreachable):
            return out("unreachable", "rota 메뉴 막대 앱에 닿지 못했거나 켜지 못했습니다.", Exit.unreachable)
        case .failure(.timedOut):
            return out("timedOut", "메뉴 막대 앱이 답하지 않았습니다. `\(commandName) status`로 확인하세요.", Exit.error)
        case .failure(.broken(let message)):
            return out("failed", message, Exit.error)
        }
    }
}
