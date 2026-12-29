import Foundation
import PurrdrCore

/// Demo 主機的 Agent 請求(#807、#762):權限請求與三個提問情境,走主機服務協定的 `agent_requests`。
///
/// - weather-app(`w2:p1`)一開始就有一個 Bash 權限請求。
/// - 在 ledger(`w1:p1`)送出觸發語:「ask one」→ 單題單選;「ask many」→ 多題、含多選與帶預覽的選項;
///   「ask race」→ 單題,送出時已被電腦先答(`answered_elsewhere` 與實際答案)。
/// - 送出「ask partial」→ 內容被收合的畫面核准(`completeness: truncated`),不能允許、可以拒絕(#1703)。
/// - 在 ledger 送出「trust」→ 資料夾信任,「ask terminal」→ 主機讀不懂畫面、只能到終端機回答;都是主機判讀畫面後送來的
///   (`source: screen`,沒有 hook 的 Pane,ADR-0037)。
/// - `-demoCodexRequests` 情境(#1048):notes(Codex,`w3:p1`)一開始有一張 Bash 核准卡(選項一律空,帶工作資料夾);
///   答了之後接著開一張提問卡(`discuss_available` 為 false、選項附描述)。拒絕並附理由時,主機回報理由沒送到 Codex。
/// - 在 Orca 的對話送出「ask approval」(#1606):其他來源的核准(主機給的選項),答了之後接著一題提問。
/// 範例文字是自己寫的;狀態只在記憶體。
actor DemoAgentRequests {
    /// 推給訂閱者的變化。
    enum Event: Sendable, Equatable {
        case opened(HostServiceProtocol.AgentRequest)
        case closed(id: String, outcome: HostServiceProtocol.AgentRequestOutcome)
    }

    /// 回答提問的結果;識別碼不認得或已結束是 `nil`。
    struct QuestionReply: Sendable, Equatable {
        var outcome: HostServiceProtocol.QuestionOutcome
        var actualAnswers: [HostServiceProtocol.QuestionActualAnswer]?
        /// 提問所在的 Pane 與對話紀錄會記下的結果。
        var paneID: String
        var recorded: QuestionResult
    }

    private struct Entry {
        var request: HostServiceProtocol.AgentRequest
        var isRace: Bool
    }

    static let permissionRequestID = "demo-permission-bash"
    static let codexPermissionRequestID = "demo-permission-codex"
    static let codexQuestionRequestID = "demo-question-codex"
    static let codexPaneID = "w3:p1"
    static let sourcePermissionRequestID = "demo-source-permission"
    static let sourceQuestionRequestID = "demo-source-question"
    private static let sessionID = "d3m0d3m0-0000-4000-8000-000000000001"

    private var entries: [Entry] = []
    private var subscribers: [UUID: AsyncStream<Event>.Continuation] = [:]
    private var openedCount = 0

    init(includesCodex: Bool = false) {
        entries = [Entry(request: Self.bashPermission(), isRace: false)]
        if includesCodex { entries.append(Entry(request: Self.codexPermission(), isRace: false)) }
    }

    /// 目前還在等的請求。
    func pending() -> [HostServiceProtocol.AgentRequest] {
        entries.map(\.request)
    }

    /// 訂閱變化;不再讀時呼叫 `unsubscribe`。
    func subscribe() -> (id: UUID, events: AsyncStream<Event>) {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        subscribers[id] = continuation
        return (id, stream)
    }

    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)?.finish()
    }

    /// 這個 Pane 有沒有還在等的請求(其他來源對話的狀態靠它)。
    func isWaiting(paneID: String) -> Bool {
        entries.contains { $0.request.paneId == paneID }
    }

    /// 其他來源的對話送出「ask approval」:開一張核准;其他文字回 `false`。
    func openSourceApproval(text: String, paneID: String) -> Bool {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "ask approval" else { return false }
        let request = HostServiceProtocol.AgentRequest(
            agentRequestId: Self.sourcePermissionRequestID, kind: .permission, paneId: paneID, sessionId: "",
            openedAt: Int(Date().timeIntervalSince1970), permission: Self.sourcePermission, source: .agentSource)
        entries.removeAll { $0.request.paneId == paneID }
        entries.append(Entry(request: request, isRace: false))
        broadcast(.opened(request))
        return true
    }

    /// 送出的 prompt 是觸發語就開一個提問;回傳是否開了。
    @discardableResult
    func openScenario(text: String, paneID: String) -> Bool {
        let trigger = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let screenRequest = screenRequest(for: trigger, paneID: paneID) {
            entries.append(Entry(request: screenRequest, isRace: false))
            broadcast(.opened(screenRequest))
            return true
        }
        let content: HostServiceProtocol.QuestionContent
        switch trigger {
        case "ask one": content = Self.singleQuestion
        case "ask many": content = Self.manyQuestions
        case "ask race": content = Self.raceQuestion
        default: return false
        }
        openedCount += 1
        let request = HostServiceProtocol.AgentRequest(
            agentRequestId: "demo-question-\(openedCount)", kind: .question, paneId: paneID, sessionId: Self.sessionID,
            openedAt: Int(Date().timeIntervalSince1970), question: content)
        entries.append(Entry(request: request, isRace: trigger == "ask race"))
        broadcast(.opened(request))
        return true
    }

    /// 沒有 hook 的 Pane 上,主機讀畫面判讀出的請求(觸發語「trust」「ask partial」「ask terminal」)。
    private func screenRequest(for trigger: String, paneID: String) -> HostServiceProtocol.AgentRequest? {
        openedCount += 1
        let openedAt = Int(Date().timeIntervalSince1970)
        switch trigger {
        case "trust":
            return HostServiceProtocol.AgentRequest(
                agentRequestId: "demo-screen-trust-\(openedCount)", kind: .permission, paneId: paneID, sessionId: Self.sessionID,
                openedAt: openedAt, permission: Self.trustPermission, source: .screen)
        case "ask partial":
            return HostServiceProtocol.AgentRequest(
                agentRequestId: "demo-screen-partial-\(openedCount)", kind: .permission, paneId: paneID, sessionId: Self.sessionID,
                openedAt: openedAt, permission: Self.partialPermission, source: .screen)
        case "ask terminal":
            return HostServiceProtocol.AgentRequest(
                agentRequestId: "demo-screen-question-\(openedCount)", kind: .question, paneId: paneID, sessionId: Self.sessionID,
                openedAt: openedAt, question: Self.terminalOnlyQuestion, source: .screen)
        default:
            openedCount -= 1
            return nil
        }
    }

    /// 回答權限請求;回傳它所在的 Pane,識別碼不認得(或不是權限請求)是 `nil`。
    func answerPermission(id: String) -> String? {
        guard let index = entries.firstIndex(where: { $0.request.agentRequestId == id && $0.request.kind == .permission }) else { return nil }
        let paneID = entries[index].request.paneId
        entries.remove(at: index)
        broadcast(.closed(id: id, outcome: .answered))
        // Codex 的核准答完,接著問一題(演出多張卡依序出現)。
        if id == Self.codexPermissionRequestID {
            let question = HostServiceProtocol.AgentRequest(
                agentRequestId: Self.codexQuestionRequestID, kind: .question, paneId: paneID, sessionId: Self.sessionID,
                openedAt: Int(Date().timeIntervalSince1970), question: Self.codexQuestion)
            entries.append(Entry(request: question, isRace: false))
            broadcast(.opened(question))
        }
        if id == Self.sourcePermissionRequestID {
            let question = HostServiceProtocol.AgentRequest(
                agentRequestId: Self.sourceQuestionRequestID, kind: .question, paneId: paneID, sessionId: "",
                openedAt: Int(Date().timeIntervalSince1970), question: Self.sourceQuestion, source: .agentSource)
            entries.append(Entry(request: question, isRace: false))
            broadcast(.opened(question))
        }
        return paneID
    }

    /// 這張請求是 Codex 的(拒絕附理由時,主機回報理由沒送到 Codex)。
    func isCodexRequest(_ id: String) -> Bool {
        id == Self.codexPermissionRequestID || id == Self.codexQuestionRequestID
    }

    func answerQuestion(
        id: String, action: HostServiceProtocol.QuestionAction, answers: [HostServiceProtocol.QuestionAnswerItem]
    ) -> QuestionReply? {
        guard let index = entries.firstIndex(where: { $0.request.agentRequestId == id && $0.request.kind == .question }) else { return nil }
        let entry = entries.remove(at: index)
        guard entry.isRace, action == .answer else {
            broadcast(.closed(id: id, outcome: .answered))
            let questions = entry.request.question?.questions ?? []
            let recorded: QuestionResult =
                switch action {
                case .answer:
                    QuestionResult(outcome: .answered, answers: zip(questions, answers).map { question, answer in
                        .init(question: question.question, selected: answer.selected ?? [], custom: answer.text)
                    })
                case .discuss: QuestionResult(outcome: .discuss)
                default: QuestionResult(outcome: .declined)
                }
            return QuestionReply(outcome: .adopted, actualAnswers: nil, paneID: entry.request.paneId, recorded: recorded)
        }
        let actual = (entry.request.question?.questions ?? []).map {
            HostServiceProtocol.QuestionActualAnswer(question: $0.question, answer: Self.raceActualAnswer)
        }
        broadcast(.closed(id: id, outcome: .answeredOnTerminal))
        let recorded = QuestionResult(
            outcome: .answered, answers: actual.map { .init(question: $0.question, selected: [$0.answer]) })
        return QuestionReply(outcome: .answeredElsewhere, actualAnswers: actual, paneID: entry.request.paneId, recorded: recorded)
    }

    private func broadcast(_ event: Event) {
        for continuation in subscribers.values { continuation.yield(event) }
    }

    // MARK: - 範例內容

    private static let raceActualAnswer = "Clear it"

    private static func bashPermission() -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: permissionRequestID, kind: .permission, paneId: "w2:p1", sessionId: sessionID, openedAt: 1_796_169_600,
            permission: .init(toolName: "Bash", toolInputJson: #"{"command":"swift test --filter ForecastTests"}"#, options: [],
                preview: .init(state: .found, kind: .command, text: "swift test --filter ForecastTests")))
    }

    /// Codex 的 shell 指令核准:工具名稱是 Bash、內容有完整指令與工作資料夾、沒有 Claude 的選項(欄位形狀取自 purrdr.host 的範例)。
    private static func codexPermission() -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: codexPermissionRequestID, kind: .permission, paneId: codexPaneID, sessionId: sessionID, openedAt: 1_796_169_600,
            permission: .init(
                toolName: "Bash", toolInputJson: #"{"command":"/bin/zsh -lc 'swift test --filter NotesTests'","cwd":"/Users/demo/notes"}"#, options: [],
                preview: .init(
                    state: .found, kind: .command, text: "/bin/zsh -lc 'swift test --filter NotesTests'", workingDirectory: "/Users/demo/notes")))
    }

    private static let codexQuestion = HostServiceProtocol.QuestionContent(
        questions: [
            .init(
                question: "Which notes folder should the export use?", header: "Folder",
                options: [
                    .init(label: "Work", description: "Notes tagged for work."),
                    .init(label: "Personal", description: "Everything else."),
                ],
                multiSelect: false, allowOther: false)
        ],
        discussAvailable: false)

    /// 其他來源的核准:選項與語意照主機給的,「Stop」是結束這一輪、不是拒絕。
    private static let sourcePermission = HostServiceProtocol.PermissionContent(
        toolName: "Bash", toolInputJson: #"{"command":"npm run seed"}"#,
        options: [
            .init(index: 0, suggestionJson: "{}", label: "Allow", semantic: .allow),
            .init(index: 1, suggestionJson: "{}", label: "Allow for this session", semantic: .allow, persistent: true),
            .init(index: 2, suggestionJson: "{}", label: "Stop", semantic: .other, description: "Ends this turn."),
        ],
        preview: .init(state: .found, kind: .command, text: "npm run seed"))

    private static let sourceQuestion = HostServiceProtocol.QuestionContent(
        questions: [
            .init(
                question: "Which herb should be first?", header: "Herb",
                options: [.init(label: "Basil"), .init(label: "Mint")], multiSelect: false, allowOther: false)
        ],
        discussAvailable: false)

    /// 資料夾信任(取自共用案例 `claude-folder-trust`):沒有編號,游標起在 No。
    private static let trustPermission = HostServiceProtocol.PermissionContent(
        toolName: "Screen",
        toolInputJson: #"{"question":"Trust /Users/demo/ledger? Claude Code will be able to read, edit, and run files there."}"#,
        options: [
            .init(index: 0, suggestionJson: "{}", label: "No, exit", semantic: .deny),
            .init(index: 1, suggestionJson: "{}", label: "Yes, I trust this folder", semantic: .allow),
        ],
        completeness: .complete,
        screenDetails: .init(question: "Trust /Users/demo/ledger? Claude Code will be able to read, edit, and run files there."))

    /// Agent 自己收合了指令(取自共用案例 `screen-collapsed-by-the-agent`):看到的不是全部。
    private static let partialPermission = HostServiceProtocol.PermissionContent(
        toolName: "Bash command", toolInputJson: #"{"question":"Do you want to proceed?"}"#,
        options: [
            .init(index: 0, suggestionJson: "{}", label: "Yes", semantic: .allow),
            .init(index: 1, suggestionJson: "{}", label: "No", semantic: .deny),
        ],
        completeness: .truncated,
        screenDetails: .init(question: "Do you want to proceed?", content: "echo 1\necho 2\n… +12 lines (ctrl+o to expand)"))

    /// 主機讀不懂畫面:提問以 `terminal_only` 送來,只顯示題目,到終端機回答(#949)。
    private static let terminalOnlyQuestion = HostServiceProtocol.QuestionContent(
        questions: [
            .init(
                question: "Which color should the chart use?", header: "Color",
                options: [.init(label: "Blue"), .init(label: "Orange")], multiSelect: false)
        ],
        terminalOnly: true)

    private static let singleQuestion = HostServiceProtocol.QuestionContent(questions: [
        .init(
            question: "Which chart style should the monthly report use?", header: "Chart",
            options: [
                .init(label: "Bar", description: "Easy to compare months side by side."),
                .init(label: "Line", description: "Shows the trend across the whole year."),
                .init(label: "Pie", description: "Only useful for a single month’s split."),
            ],
            multiSelect: false)
    ])

    private static let manyQuestions = HostServiceProtocol.QuestionContent(questions: [
        .init(
            question: "Which color should the chart use?", header: "Color",
            options: [.init(label: "Blue"), .init(label: "Green"), .init(label: "Orange")], multiSelect: false),
        .init(
            question: "Which export formats should be generated?", header: "Export",
            options: [
                .init(label: "CSV", description: "One row per transaction.", preview: "date,memo,amount\n2026-11-01,Rent,-1200.00"),
                .init(label: "PDF", description: "A printable monthly statement."),
                .init(label: "JSON", description: "For other tools.", preview: "{\n  \"date\": \"2026-11-01\",\n  \"amount\": -1200.00\n}"),
            ],
            multiSelect: true),
        .init(
            question: "How large should the chart be?", header: "Size",
            options: [.init(label: "Small"), .init(label: "Medium"), .init(label: "Large")], multiSelect: false),
    ])

    private static let raceQuestion = HostServiceProtocol.QuestionContent(questions: [
        .init(
            question: "Keep the old forecast cache?", header: "Cache",
            options: [.init(label: "Keep it"), .init(label: raceActualAnswer)], multiSelect: false)
    ])
}
