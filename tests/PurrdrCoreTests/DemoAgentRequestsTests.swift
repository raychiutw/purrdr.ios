import Foundation
import PurrdrCore
@testable import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 的提問與權限請求(#807、#762):走主機服務協定的 agent_requests,三個提問情境與一個權限請求。
@Suite("Demo 的 Agent 請求", .timeLimit(.minutes(1)))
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
        let features = try await makeConnection().hostFeatures()

        #expect(features.contains("agent_requests"))
        #expect(features.contains("agent_questions"))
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
        #expect(questions[0].multiSelect == false)
        #expect(questions[0].options.count >= 2)
        let result = try await connection.answerQuestion(
            agentRequestID: request.agentRequestId, action: .answer, answers: [.init(selected: [questions[0].options[0].label])], note: nil)
        #expect(result.outcome == .adopted)
        #expect(try await Self.next(&updates) == .closed(id: request.agentRequestId, outcome: .answered))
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
}
