import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 的提問與權限請求(#807、#762):走主機服務協定的 agent_requests,三個提問情境與一個權限請求。
@Suite("Demo 的 Agent 請求")
struct DemoAgentRequestsTests {
    private func makeConnection() -> HTTPSHostConnection {
        HTTPSHostConnection(transport: DemoHostServiceTransport(host: DemoHost(sleep: { _ in })), deviceToken: { "demo-device-token" })
    }

    private static func next(_ iterator: inout AsyncThrowingStream<AgentRequestUpdate, any Error>.AsyncIterator) async throws -> AgentRequestUpdate {
        let update = try await iterator.next()
        return try #require(update)
    }

    private static func snapshot(_ iterator: inout AsyncThrowingStream<AgentRequestUpdate, any Error>.AsyncIterator) async throws -> [HostServiceProtocol.AgentRequest] {
        guard case .snapshot(let pending) = try await next(&iterator) else {
            Issue.record("第一項不是 snapshot")
            return []
        }
        return pending
    }

    private static func opened(_ iterator: inout AsyncThrowingStream<AgentRequestUpdate, any Error>.AsyncIterator) async throws -> HostServiceProtocol.AgentRequest {
        guard case .opened(let request) = try await next(&iterator) else {
            Issue.record("不是 opened")
            throw HostServiceError.unexpectedResponse
        }
        return request
    }

    @Test("握手宣告 agent_requests 與 agent_questions")
    func welcomeAdvertisesRequestFeatures() async throws {
        let connection = makeConnection()

        #expect(await connection.hostAdvertises(.agentRequests) == true)
        #expect(await connection.hostAdvertises(.agentQuestions) == true)
    }

    @Test("訂閱:weather-app 一開始就有一個 Bash 權限請求;答了之後那個 pane 不再卡住,請求結束")
    func weatherAppPermissionRequest() async throws {
        let connection = makeConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        let pending = try await Self.snapshot(&updates)
        let permission = try #require(pending.first { $0.kind == .permission })
        #expect(permission.paneId == "w2:p1")
        #expect(permission.permission?.toolName == "Bash")

        _ = try await connection.answerPermission(agentRequestID: permission.agentRequestId, choice: .allowOnce)

        let closed = try await Self.next(&updates)
        #expect(closed == .closed(id: permission.agentRequestId, outcome: .answered))
        let snapshot = try await connection.readSnapshot()
        #expect(snapshot.agents.first { $0.paneID == "w2:p1" }?.status != .blocked)
    }

    @Test("情境一「ask one」:單題單選;答了採用,請求結束")
    func singleQuestionScenario() async throws {
        let connection = makeConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await Self.snapshot(&updates)

        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask one", wait: nil, expecting: .none)

        let request = try await Self.opened(&updates)
        #expect(request.kind == .question)
        #expect(request.paneId == "w1:p1")
        let questions = try #require(request.question?.questions)
        #expect(questions.count == 1)
        #expect(try questions.element(at: 0).multiSelect == false)
        #expect(try questions.element(at: 0).options.count >= 2)
        let result = try await connection.answerQuestion(
            agentRequestID: request.agentRequestId, action: .answer, answers: [.init(selected: [questions.element(at: 0).options.element(at: 0).label])], note: nil)
        #expect(result.outcome == .adopted)
        #expect(try await Self.next(&updates) == .closed(id: request.agentRequestId, outcome: .answered))
    }

    @Test("答完的提問寫進示範對話:聊天紀錄看得到題目與選的答案")
    func answeredQuestionIsRecorded() async throws {
        let host = DemoHost(sleep: { _ in })
        let connection = HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await Self.snapshot(&updates)
        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask one", wait: nil, expecting: .none)
        let request = try await Self.opened(&updates)
        let question = try #require(request.question?.questions.first)

        _ = try await connection.answerQuestion(
            agentRequestID: request.agentRequestId, action: .answer, answers: [.init(selected: ["Line"], text: "with a legend")], note: nil)

        let ledger = DemoTranscripts.ledger
        let messages = try await DemoConversationReader(host: host).messages(sessionID: ledger.sessionID, cwd: ledger.cwd)
        let recorded = Conversation.items(from: messages).flatMap { item -> [QuestionResult] in
            guard case .toolRun(let run) = item else { return [] }
            return run.steps.compactMap { if case .call(let call) = $0.kind { call.questionResult } else { nil } }
        }
        #expect(recorded.last == QuestionResult(
            outcome: .answered, answers: [.init(question: question.question, selected: ["Line"], custom: "with a legend")]))
    }

    @Test("情境二「ask many」:多題,其中有多選與帶預覽的選項")
    func manyQuestionsScenario() async throws {
        let connection = makeConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await Self.snapshot(&updates)

        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask many", wait: nil, expecting: .none)

        let questions = try #require(try await Self.opened(&updates).question?.questions)
        #expect(questions.count >= 3)
        #expect(questions.contains { $0.multiSelect })
        #expect(questions.contains { !$0.multiSelect })
        #expect(questions.flatMap(\.options).contains { $0.preview != nil })
    }

    @Test("情境三「ask race」:送出時已被電腦先答,回 answered_elsewhere 與實際答案")
    func answeredOnComputerScenario() async throws {
        let connection = makeConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await Self.snapshot(&updates)
        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask race", wait: nil, expecting: .none)
        let request = try await Self.opened(&updates)
        let option = try #require(request.question?.questions.first?.options.first?.label)

        let result = try await connection.answerQuestion(
            agentRequestID: request.agentRequestId, action: .answer, answers: [.init(selected: [option])], note: nil)

        #expect(result.outcome == .answeredElsewhere)
        #expect(result.actualAnswers?.isEmpty == false)
        #expect(result.actualAnswers?.first?.answer != option)
    }

    @Test("已結束的請求再回答:丟 gone")
    func answeringTwiceIsGone() async throws {
        let connection = makeConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await Self.snapshot(&updates)
        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask one", wait: nil, expecting: .none)
        let request = try await Self.opened(&updates)
        _ = try await connection.answerQuestion(agentRequestID: request.agentRequestId, action: .cancel, answers: [], note: nil)

        await #expect(throws: AgentRequestError.gone) {
            _ = try await connection.answerQuestion(agentRequestID: request.agentRequestId, action: .answer, answers: [], note: nil)
        }
    }
    // MARK: Codex 情境(#1048)

    private func makeCodexConnection() -> HTTPSHostConnection {
        HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(scenario: .codexRequests, sleep: { _ in })), deviceToken: { "demo-device-token" })
    }

    @Test("Codex 情境:握手宣告 codex_approval;其他情境不宣告")
    func codexScenarioAdvertisesCodexApproval() async throws {
        #expect(try await makeCodexConnection().hostServiceInfo().features?.contains("codex_approval") == true)
        #expect(try await makeConnection().hostServiceInfo().features?.contains("codex_approval") == false)
    }

    @Test("Codex 情境:notes(w3:p1)一開始有 Bash 核准,選項空、指令與工作資料夾可解;其他情境沒有")
    func codexScenarioStartsWithBashPermission() async throws {
        var updates = try await makeCodexConnection().subscribeToAgentRequests().makeAsyncIterator()
        let pending = try await Self.snapshot(&updates)
        let codex = try #require(pending.first { $0.paneId == "w3:p1" })
        #expect(codex.kind == .permission)
        let permission = try #require(codex.permission)
        #expect(permission.toolName == "Bash")
        #expect(permission.options.isEmpty)
        #expect(ApprovalText.workingFolder(of: permission) != nil)

        var plain = try await makeConnection().subscribeToAgentRequests().makeAsyncIterator()
        #expect(try await Self.snapshot(&plain).contains { $0.paneId == "w3:p1" } == false)
    }

    @Test("Codex 情境:答了核准後接著開一張提問(不顯示討論、選項有描述);答完提問結束")
    func codexPermissionThenQuestion() async throws {
        let connection = makeCodexConnection()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        let pending = try await Self.snapshot(&updates)
        let permission = try #require(pending.first { $0.paneId == "w3:p1" })

        _ = try await connection.answerPermission(agentRequestID: permission.agentRequestId, choice: .allowOnce)
        #expect(try await Self.next(&updates) == .closed(id: permission.agentRequestId, outcome: .answered))
        let question = try await Self.opened(&updates)
        #expect(question.kind == .question)
        #expect(question.paneId == "w3:p1")
        let content = try #require(question.question)
        #expect(content.discussAvailable == false)
        #expect(content.terminalOnly == nil)
        #expect(try content.questions.element(at: 0).options.allSatisfy { $0.description != nil })

        let result = try await connection.answerQuestion(
            agentRequestID: question.agentRequestId, action: .answer, answers: [.init(selected: ["Work"])], note: nil)
        #expect(result.outcome == .adopted)
    }

    @Test("Codex 情境:拒絕並附理由,主機回報理由沒送到 Codex;一般拒絕沒有這個欄位")
    func codexDenyReasonNotDelivered() async throws {
        let withReason = makeCodexConnection()
        _ = try await withReason.subscribeToAgentRequests()
        let receipt = try await withReason.answerPermission(agentRequestID: DemoAgentRequests.codexPermissionRequestID, choice: .denyWithReason("改跑別的"))
        #expect(receipt.reasonDelivered == false)

        let plain = makeCodexConnection()
        _ = try await plain.subscribeToAgentRequests()
        #expect(try await plain.answerPermission(agentRequestID: DemoAgentRequests.codexPermissionRequestID, choice: .deny).reasonDelivered == nil)
    }
}
