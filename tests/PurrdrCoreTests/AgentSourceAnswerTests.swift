import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 回答其他對話來源的核准與提問(#1606):選項、理由與結果全部照主機給的,不認來源名稱。
@MainActor
@Suite("其他對話來源:回答核准與提問")
struct AgentSourceAnswerTests {
    typealias Host = AgentRequestsModelTests.FakeAgentRequestHost
    typealias Option = HostServiceProtocol.PermissionOption

    private nonisolated static let pane = "n:chat-1"
    private nonisolated static let features = ["agent_requests", "agent_questions", "deny_reason"]

    private nonisolated static func option(
        _ index: Int, _ semantic: HostServiceProtocol.PermissionOptionSemantic, persistent: Bool? = nil, acceptsText: Bool? = nil
    ) -> Option {
        Option(index: index, suggestionJson: "{}", label: "L\(index)", semantic: semantic, persistent: persistent, acceptsText: acceptsText)
    }

    private nonisolated static let codexOptions = [option(0, .allow), option(1, .other)]
    private nonisolated static let claudeOptions = [option(0, .allow), option(1, .allow, persistent: true), option(2, .deny, acceptsText: true)]

    private nonisolated static func permission(
        options: [Option] = claudeOptions, source: HostServiceProtocol.AgentRequestSource? = .agentSource
    ) -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: "a", kind: .permission, paneId: pane, sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: "{}", options: options), source: source)
    }

    private nonisolated static func question(source: HostServiceProtocol.AgentRequestSource? = .agentSource) -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: "q", kind: .question, paneId: pane, sessionId: "s", openedAt: 1,
            question: .init(
                questions: [.init(question: "Which?", options: [.init(label: "A"), .init(label: "B")], multiSelect: false)],
                discussAvailable: false),
            source: source)
    }

    private static func observing(
        _ host: Host, _ request: HostServiceProtocol.AgentRequest
    ) async -> (model: AgentRequestsModel, task: Task<Void, Never>) {
        let model = AgentRequestsModel(host: host)
        let task = Task { await model.observe() }
        await pollWhile { host.subscriptions.withLock({ $0 }) == 0 }
        host.push(.snapshot([request]))
        await pollWhile { !model.isLive }
        return (model, task)
    }

    // MARK: - 按鈕與理由

    struct ButtonCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var source: HostServiceProtocol.AgentRequestSource?
        var options: [Option]
        var fixed: Bool
        var listed: [Int]
        var takesReason: Bool
    }

    nonisolated static let buttons: [ButtonCase] = [
        .init(testDescription: "hook:固定兩顆加建議", source: nil, options: [option(0, .allow)], fixed: true, listed: [0], takesReason: true),
        .init(testDescription: "畫面:固定兩顆,重複的不列", source: .screen, options: claudeOptions, fixed: true, listed: [1], takesReason: true),
        .init(testDescription: "其他來源:只有主機給的選項,照順序", source: .agentSource, options: claudeOptions, fixed: false, listed: [0, 1, 2], takesReason: true),
        .init(testDescription: "其他來源:沒有能附文字的拒絕", source: .agentSource, options: codexOptions, fixed: false, listed: [0, 1], takesReason: false),
        .init(testDescription: "其他來源:other 能附文字也不是拒絕", source: .agentSource, options: [option(0, .other, acceptsText: true)], fixed: false, listed: [0], takesReason: false),
    ]

    @Test("哪些按鈕、輸入列能不能當拒絕理由", arguments: buttons)
    func buttonTable(_ row: ButtonCase) throws {
        let content = try #require(Self.permission(options: row.options, source: row.source).permission)

        #expect(content.showsFixedDecisions(source: row.source) == row.fixed)
        #expect(content.extraOptions(source: row.source).map(\.index) == row.listed)
        #expect(content.takesDenyReason(source: row.source) == row.takesReason)
    }

    @Test("拒絕理由:其他來源改走能附文字的拒絕選項,不送 deny")
    func denyReasonUsesTheDenyOption() async {
        let host = Host(features: Self.features)
        let setup = await Self.observing(host, Self.permission())
        defer { setup.task.cancel() }

        let outcome = await setup.model.answer(.denyWithReason("  use rg  "), forPane: Self.pane)

        #expect(outcome == .sent)
        #expect(host.answers.withLock { $0.map(\.choice) } == [.optionWithText(2, "use rg")])
    }

    @Test("拒絕理由沒送到:其他來源的拒絕選項也照實說")
    func denyOptionReasonNotDelivered() async {
        let host = Host(features: Self.features)
        host.receipt.withLock { $0 = PermissionAnswerReceipt(reasonDelivered: false, outcome: .delivered) }
        let setup = await Self.observing(host, Self.permission())
        defer { setup.task.cancel() }

        #expect(await setup.model.answer(.optionWithText(2, "no"), forPane: Self.pane) == .sentReasonNotDelivered)
        #expect(setup.model.board.cards.first?.resolution == .deniedReasonNotDelivered)
    }

    @Test("沒有能附文字的拒絕選項:輸入列不當理由,也什麼都不送")
    func noDenyOptionNoReason() async {
        let host = Host(features: Self.features)
        let setup = await Self.observing(host, Self.permission(options: Self.codexOptions))
        defer { setup.task.cancel() }

        #expect(setup.model.denyReasonCard(forPane: Self.pane) == nil)
        #expect(await setup.model.answer(.denyWithReason("x"), forPane: Self.pane) == .failed)
        #expect(host.answers.withLock { $0.isEmpty })
    }

    // MARK: - 核准的結果

    struct PermissionCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var outcome: HostServiceProtocol.PermissionAnswerOutcome
        var actual: String?
        var expected: AgentRequestsModel.AnswerOutcome
        /// 主機重讀的清單裡還有沒有它(只有結果不明才重讀)。
        var stillPending = true
        var resolution: AgentRequestResolution?
        var unproven = false
    }

    nonisolated static let permissionOutcomes: [PermissionCase] = [
        .init(testDescription: "delivered", outcome: .delivered, expected: .sent, resolution: .answered),
        .init(testDescription: "accepted:主機收下並結束請求", outcome: .accepted, expected: .sent, resolution: .answered),
        .init(testDescription: "unconfirmed 仍在等:可再答", outcome: .unconfirmed, expected: .unconfirmed, resolution: nil, unproven: true),
        .init(testDescription: "unconfirmed 已不在", outcome: .unconfirmed, expected: .unconfirmed, stillPending: false, resolution: .gone),
        .init(testDescription: "看不懂的結果不當成功", outcome: .unrecognized, expected: .unconfirmed, resolution: nil, unproven: true),
        .init(testDescription: "別處已答", outcome: .answeredElsewhere, actual: "L1", expected: .answeredElsewhere,
              resolution: .permissionAnsweredElsewhere(option: "L1")),
    ]

    @Test("核准結果", arguments: permissionOutcomes)
    func permissionOutcome(_ row: PermissionCase) async {
        let host = Host(features: Self.features)
        host.receipt.withLock { $0 = PermissionAnswerReceipt(outcome: row.outcome, actualOption: row.actual) }
        host.reread.withLock { $0 = row.stillPending ? [Self.permission()] : [] }
        let setup = await Self.observing(host, Self.permission())
        defer { setup.task.cancel() }

        let outcome = await setup.model.answer(.option(0), forPane: Self.pane)
        await setup.model.refreshing?.value

        #expect(outcome == row.expected)
        #expect(setup.model.board.cards.first?.resolution == row.resolution)
        #expect(setup.model.isAnswerUnproven("a") == row.unproven)
        #expect(host.answers.withLock { $0.count } == 1)
    }

    @Test("結果不明後再答一次:提示收掉")
    func unprovenClearsOnNextAnswer() async {
        let host = Host(features: Self.features)
        host.receipt.withLock { $0 = PermissionAnswerReceipt(outcome: .unconfirmed) }
        host.reread.withLock { $0 = [Self.permission()] }
        let setup = await Self.observing(host, Self.permission())
        defer { setup.task.cancel() }
        _ = await setup.model.answer(.option(0), forPane: Self.pane)
        await setup.model.refreshing?.value

        host.receipt.withLock { $0 = PermissionAnswerReceipt(outcome: .delivered) }
        _ = await setup.model.answer(.option(0), forPane: Self.pane)

        #expect(!setup.model.isAnswerUnproven("a"))
    }

    @Test("主機的結束通知比回覆早到:仍顯示「別處已答」")
    func closeBeforeReplyKeepsElsewhere() async {
        let host = Host(features: Self.features)
        host.receipt.withLock { $0 = PermissionAnswerReceipt(outcome: .answeredElsewhere, actualOption: "L1") }
        let setup = await Self.observing(host, Self.permission())
        defer { setup.task.cancel() }
        let model = setup.model
        host.beforeAnswer.withLock {
            $0 = {
                host.push(.closed(id: "a", outcome: .answeredOnTerminal))
                await pollWhile { await MainActor.run { model.board.cards.first?.resolution == nil } }
            }
        }

        _ = await model.answer(.option(0), forPane: Self.pane)

        #expect(model.board.cards.first?.resolution == .permissionAnsweredElsewhere(option: "L1"))
    }

    // MARK: - 錯誤

    struct ErrorCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var error: any Error
        var isRequestChanged: Bool
    }

    nonisolated static let errors: [ErrorCase] = [
        .init(testDescription: "請求換了", error: AgentRequestError.changed, isRequestChanged: true),
        .init(testDescription: "來源不能用", error: HostServiceError.agentSourceUnavailable(message: "raw english"), isRequestChanged: false),
        .init(testDescription: "來源拒絕", error: HerdrError.herdr(code: "agent_action_refused", message: "raw english"), isRequestChanged: false),
        .init(testDescription: "不支援", error: HerdrError.herdr(code: "agent_action_unsupported", message: "raw english"), isRequestChanged: false),
    ]

    @Test("核准被拒:卡片仍在等,說明是白話、沒有主機原文", arguments: errors)
    func permissionErrors(_ row: ErrorCase) async {
        let host = Host(features: Self.features, answerError: row.error)
        let setup = await Self.observing(host, Self.permission())
        defer { setup.task.cancel() }

        let outcome = await setup.model.answer(.option(0), forPane: Self.pane)

        if row.isRequestChanged {
            #expect(outcome == .requestChanged)
        } else if case .rejected(let text) = outcome {
            #expect(!text.isEmpty && !text.contains("raw english"))
        } else {
            Issue.record("不是 rejected:\(outcome)")
        }
        #expect(setup.model.board.cards.first?.isAwaiting == true)
    }

    @Test("提問被拒:草稿保留", arguments: errors)
    func questionErrors(_ row: ErrorCase) async throws {
        let host = Host(features: Self.features, questionError: row.error)
        let setup = await Self.observing(host, Self.question())
        defer { setup.task.cancel() }
        let card = try #require(setup.model.questionCardModel(forRequest: "q"))

        await card.tapOption(0)

        if row.isRequestChanged {
            #expect(card.failure == .requestChanged)
        } else if case .rejected(let text)? = card.failure {
            #expect(!text.isEmpty && !text.contains("raw english"))
        } else {
            Issue.record("不是 rejected:\(String(describing: card.failure))")
        }
        #expect(card.session.isSelected(option: 0, in: 0))
        #expect(setup.model.board.cards.first?.isAwaiting == true)
    }

    // MARK: - 提問

    struct QuestionCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var source: HostServiceProtocol.AgentRequestSource?
        var outcome: HostServiceProtocol.QuestionOutcome
        var expected: AgentRequestsModel.QuestionOutcome
        var resolution: AgentRequestResolution?
        var unproven = false
    }

    nonisolated static let questionOutcomes: [QuestionCase] = [
        .init(testDescription: "adopted", source: .agentSource, outcome: .adopted, expected: .adopted, resolution: .answered),
        .init(testDescription: "accepted:主機收下並結束請求", source: .agentSource, outcome: .accepted, expected: .adopted, resolution: .answered),
        .init(testDescription: "其他來源 unconfirmed:可再答", source: .agentSource, outcome: .unconfirmed,
              expected: .unconfirmed(leftoverInput: false), resolution: nil, unproven: true),
        .init(testDescription: "看不懂的結果不當成功", source: .agentSource, outcome: .unrecognized,
              expected: .unconfirmed(leftoverInput: false), resolution: nil, unproven: true),
        .init(testDescription: "hook 的 unconfirmed 照舊", source: nil, outcome: .unconfirmed,
              expected: .unconfirmed(leftoverInput: false), resolution: .unconfirmed),
    ]

    @Test("提問結果", arguments: questionOutcomes)
    func questionOutcome(_ row: QuestionCase) async {
        let host = Host(features: Self.features, questionOutcome: row.outcome)
        host.reread.withLock { $0 = [Self.question(source: row.source)] }
        let setup = await Self.observing(host, Self.question(source: row.source))
        defer { setup.task.cancel() }

        let outcome = await setup.model.answerQuestion(.answer, answers: [.init(selected: ["A"])], forRequest: "q")
        await setup.model.refreshing?.value

        #expect(outcome == row.expected)
        #expect(setup.model.board.cards.first?.resolution == row.resolution)
        #expect(setup.model.isAnswerUnproven("q") == row.unproven)
    }

    @Test("能不能取消或跳過:其他來源只能回答", arguments: [
        (HostServiceProtocol.AgentRequestSource?.some(.agentSource), false), (.some(.screen), true), (nil, true),
    ])
    func cancelAvailability(_ source: HostServiceProtocol.AgentRequestSource?, _ offers: Bool) async throws {
        let host = Host(features: Self.features)
        let setup = await Self.observing(host, Self.question(source: source))
        defer { setup.task.cancel() }
        let card = try #require(setup.model.questionCardModel(forRequest: "q"))

        #expect(card.offersCancel == offers)
        await card.cancel()
        #expect(host.questionAnswers.withLock { $0.count } == (offers ? 1 : 0))
    }

    // MARK: - 核准全文

    struct FullTextCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var source: HostServiceProtocol.AgentRequestSource?
        var preview: String
        var shown: Bool
    }

    nonisolated static let fullText: [FullTextCase] = [
        .init(testDescription: "主機的預覽被截短", source: .agentSource, preview: String(repeating: "x", count: 2000) + "…", shown: true),
        .init(testDescription: "預覽完整", source: .agentSource, preview: "npm test", shown: false),
        .init(testDescription: "只是以刪節號結尾", source: .agentSource, preview: "waiting…", shown: false),
        .init(testDescription: "herdr 不變", source: nil, preview: String(repeating: "x", count: 2000) + "…", shown: false),
    ]

    @Test("預覽被截短時能看全文", arguments: fullText)
    func fullTextTable(_ row: FullTextCase) {
        let content = HostServiceProtocol.PermissionContent(
            toolName: "Bash", toolInputJson: "the whole input", options: [],
            preview: .init(state: .found, kind: .raw, text: row.preview))

        #expect(ApprovalText.fullText(of: content, source: row.source) == (row.shown ? "the whole input" : nil))
    }

    // MARK: - 連線層與主機範例

    @Test("主機的 agent_request_changed 型別化,不是看不懂的錯誤")
    func requestChangedIsTyped() async throws {
        let connection = HTTPSHostConnection(
            transport: RequestSocket(
                features: ["agent_requests"], readOnly: false, pending: #"{"agent_request_id":"a1","kind":"permission","pane_id":"p","session_id":"s","opened_at":1}"#,
                answerError: "agent_request_changed", questionResult: "{}", messageDelivered: nil),
            deviceToken: { "token-ok" })

        await #expect(throws: AgentRequestError.changed) {
            _ = try await connection.answerPermission(agentRequestID: "a1", choice: .option(0))
        }
        await #expect(throws: AgentRequestError.changed) {
            _ = try await connection.answerQuestion(agentRequestID: "a1", action: .answer, answers: [], note: nil)
        }
        await connection.disconnect()
    }

    @Test("主機的結果範例:outcome 與實際選的選項帶到回執")
    func receiptFromSharedExample() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/examples/server.permission-answer-result-answered-elsewhere.json")
        let result = try JSONDecoder().decode(HostServiceProtocol.PermissionAnswerResult.self, from: Data(contentsOf: url))

        let receipt = PermissionAnswerReceipt(result: result)

        #expect(receipt.outcome == .answeredElsewhere)
        #expect(receipt.actualOption == "Allow for this session")
    }
}
