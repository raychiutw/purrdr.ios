import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 核准與提問回答後的本機回音(`AnswerEcho`)經真正的聊天 model:回答時記下對話位置(`echoAnchorProviders`),
/// 之後每次輪詢讀到新的對話紀錄(`refreshAnsweredCard`)才決定要不要收起。
/// 錨點找不到、對話一開始是空的、先前同一串工具裡已有相同答案這幾種情況都在這裡守住。
@MainActor
@Suite("回答回音的收起(整合)", .timeLimit(.minutes(2)))
struct AnswerEchoIntegrationTests {
    static let paneID = ConversationModelTests.paneID

    final class Host: AgentRequestHosting {
        private let continuation = Mutex<AsyncThrowingStream<AgentRequestUpdate, any Error>.Continuation?>(nil)
        let subscribed = Mutex(false)
        func hostFeatures() async throws -> [String] { ["agent_requests", "agent_questions", "deny_reason"] }
        func isReadOnlyDevice() async throws -> Bool { false }
        func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
            let (stream, continuation) = AsyncThrowingStream<AgentRequestUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscribed.withLock { $0 = true }
            return stream
        }
        func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt { .init() }
        func answerQuestion(
            agentRequestID: String, action: HostServiceProtocol.QuestionAction,
            answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
        ) async throws -> HostServiceProtocol.QuestionAnswerResult {
            .init(requestId: "r", agentRequestId: agentRequestID, outcome: .adopted, actualAnswers: nil, leftoverInput: nil)
        }
        func push(_ update: AgentRequestUpdate) { continuation.withLock { $0 }?.yield(update) }
    }

    struct Fixture {
        let setup: ConversationSendTests.Setup
        let requests: AgentRequestsModel
        let host: Host
        let observing: Task<Void, Never>
    }

    static func permission(_ id: String) -> HostServiceProtocol.AgentRequest {
        .init(
            agentRequestId: id, kind: .permission, paneId: paneID, sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: #"{"command":"ls"}"#, options: []))
    }

    static func question(_ id: String) -> HostServiceProtocol.AgentRequest {
        .init(
            agentRequestId: id, kind: .question, paneId: paneID, sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Q", options: [.init(label: "甲"), .init(label: "乙")], multiSelect: false)]))
    }

    static func fixture(pending: [HostServiceProtocol.AgentRequest]) async throws -> Fixture {
        let setup = try await ConversationSendTests.opened()
        let host = Host()
        let requests = AgentRequestsModel(host: host)
        setup.model.agentRequests = requests
        let observing = Task { await requests.observe() }
        await pollWhile(interval: .milliseconds(10)) { !host.subscribed.withLock({ $0 }) }
        host.push(.snapshot(pending))
        await pollWhile(interval: .milliseconds(10)) { !requests.isLive }
        return Fixture(setup: setup, requests: requests, host: host, observing: observing)
    }

    // MARK: 對話紀錄行(Claude Code 格式,uuid 只要不重複)

    private static func line(_ uuid: String, type: String, message: String) -> String {
        #"{"parentUuid":null,"isSidechain":false,"type":"\#(type)","message":\#(message),"uuid":"00000000-0000-4000-8000-0000000001\#(uuid)","timestamp":"2026-11-13T23:59:00.000Z","sessionId":"0000c1a0-0000-4000-8000-000000000001","cwd":"/Users/demo/Projects/ledger","version":"2.1.323"}"#
    }

    static func userText(_ uuid: String, _ text: String) -> String {
        line(uuid, type: "user", message: #"{"role":"user","content":"\#(text)"}"#)
    }

    static func agentText(_ uuid: String, _ text: String) -> String {
        line(uuid, type: "assistant", message: #"{"role":"assistant","content":[{"type":"text","text":"\#(text)"}]}"#)
    }

    static func askCall(_ uuid: String, toolID: String, question: String = "Q") -> String {
        let input = #"{"questions":[{"question":"\#(question)","header":"H","multiSelect":false,"options":[{"label":"甲","description":"d"},{"label":"乙","description":"d"}]}]}"#
        return line(uuid, type: "assistant", message: #"{"role":"assistant","content":[{"type":"tool_use","id":"\#(toolID)","name":"AskUserQuestion","input":\#(input)}]}"#)
    }

    static func askResult(_ uuid: String, toolID: String, question: String = "Q", answer: String) -> String {
        let text = #"User has answered your questions: \"\#(question)\"=\"\#(answer)\". You can now continue with the user's answers in mind."#
        return line(uuid, type: "user", message: #"{"role":"user","content":[{"tool_use_id":"\#(toolID)","type":"tool_result","content":"\#(text)","is_error":false}]}"#)
    }

    static func append(_ lines: [String], to setup: ConversationSendTests.Setup) async throws {
        try setup.shell.append(Data((lines.joined(separator: "\n") + "\n").utf8), to: ConversationModelTests.transcriptPath)
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot())
        await setup.model.poll()
    }

    static func poll(_ setup: ConversationSendTests.Setup) async {
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot())
        await setup.model.poll()
    }

    // MARK: 核准

    @Test("核准回音:沒有新紀錄時一直留著;錨點之後出現較新的 Agent 文字才收起")
    func approvalEchoStaysUntilNewerRecord() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        _ = await f.requests.answer(.allowOnce, forPane: Self.paneID)
        #expect(f.setup.model.lastAnswer?.choice == "Allowed once")

        await Self.poll(f.setup)
        #expect(f.setup.model.lastAnswer?.choice == "Allowed once", "沒有新紀錄,回音不能消失")

        try await Self.append([Self.agentText("a1", "好的,已經執行")], to: f.setup)
        #expect(f.setup.model.lastAnswer == nil, "紀錄已有較新的內容,回音收起")
    }

    @Test("錨點遺失(id 之後找不到):無法判斷,回音保留,連新一輪的使用者訊息也不誤收")
    func lostAnchorKeepsEcho() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        f.requests.echoAnchorProviders[Self.paneID] = { .init(position: .entry("vanished")) }
        _ = await f.requests.answer(.allowOnce, forPane: Self.paneID)

        try await Self.append([Self.userText("a2", "接著做"), Self.agentText("a3", "收到")], to: f.setup)

        #expect(f.setup.model.lastAnswer?.choice == "Allowed once")
    }

    @Test("聊天沒有回報位置(沒有錨點):無法判斷,回音保留")
    func missingAnchorProviderKeepsEcho() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        f.requests.echoAnchorProviders[Self.paneID] = nil
        _ = await f.requests.answer(.allowOnce, forPane: Self.paneID)

        try await Self.append([Self.agentText("a4", "收到")], to: f.setup)

        #expect(f.setup.model.lastAnswer?.choice == "Allowed once")
    }

    @Test("回答時對話還是空的(.start):之後使用者送出新訊息就是新一輪,回音收起")
    func startAnchorSettlesOnNewTurn() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        f.requests.echoAnchorProviders[Self.paneID] = { .init(position: .start) }
        _ = await f.requests.answer(.allowOnce, forPane: Self.paneID)
        #expect(f.setup.model.lastAnswer != nil)

        try await Self.append([Self.userText("a5", "接著做")], to: f.setup)

        #expect(f.setup.model.lastAnswer == nil)
    }

    // MARK: 提問

    @Test("提問回音:沒有新紀錄時留著;Agent 寫了新文字(這一輪已往下走)就收起,不管答案是否相同")
    func questionEchoSettlesWhenTranscriptCarriesTheAnswer() async throws {
        let f = try await Self.fixture(pending: [Self.question("q1")])
        defer { f.observing.cancel() }
        let outcome = await f.requests.answerQuestion(.answer, answers: [.init(selected: ["甲"])], forRequest: "q1")
        #expect(outcome == .adopted)
        #expect(f.setup.model.lastAnswer == AnsweredPrompt(question: "Q", choice: "甲"))

        try await Self.append([Self.askCall("b2", toolID: "toolu_q1"), Self.askResult("b3", toolID: "toolu_q1", answer: "乙")], to: f.setup)
        #expect(f.setup.model.lastAnswer == nil, "紀錄裡出現較新的 Agent 紀錄就收起,即使答案不同")
    }

    @Test("提問回音:錨點之後沒有任何新紀錄時一直留著")
    func questionEchoStaysWithoutNewRecords() async throws {
        let f = try await Self.fixture(pending: [Self.question("q1")])
        defer { f.observing.cancel() }
        _ = await f.requests.answerQuestion(.answer, answers: [.init(selected: ["甲"])], forRequest: "q1")
        await Self.poll(f.setup)
        #expect(f.setup.model.lastAnswer != nil)
    }

    @Test("先前同一串裡已有相同答案的提問:只看回答之後新增的呼叫,不誤判已帶出")
    func earlierIdenticalAnswerInSameRunIsNotCounted() async throws {
        let f = try await Self.fixture(pending: [])
        defer { f.observing.cancel() }
        // 先前已經有一組「Q=甲」寫在紀錄裡(與之後的回答完全相同)。
        try await Self.append([Self.askCall("c1", toolID: "toolu_old"), Self.askResult("c2", toolID: "toolu_old", answer: "甲")], to: f.setup)
        f.host.push(.opened(Self.question("q2")))
        await pollWhile(interval: .milliseconds(10)) { f.requests.board.cards.first { $0.id == "q2" } == nil }

        _ = await f.requests.answerQuestion(.answer, answers: [.init(selected: ["甲"])], forRequest: "q2")
        await Self.poll(f.setup)
        #expect(f.setup.model.lastAnswer == AnsweredPrompt(question: "Q", choice: "甲"), "舊的同樣答案不能讓新回音收起")

        try await Self.append([Self.askCall("c3", toolID: "toolu_new"), Self.askResult("c4", toolID: "toolu_new", answer: "甲")], to: f.setup)
        #expect(f.setup.model.lastAnswer == nil)
    }

    @Test("紀錄用新版結果文字「Your questions have been answered」帶出同樣答案時,回音也要收起")
    func echoSettlesWhenTranscriptUsesNewResultFormat() async throws {
        let question = "要怎麼處理?(重新配對)"
        let label = "確認後接受新金鑰 (Recommended)"
        let f = try await Self.fixture(pending: [
            .init(
                agentRequestId: "q9", kind: .question, paneId: Self.paneID, sessionId: "s", openedAt: 1,
                question: .init(questions: [.init(question: question, header: "重裝重新配對", options: [.init(label: label), .init(label: "維持擋下")], multiSelect: false)]))
        ])
        defer { f.observing.cancel() }
        _ = await f.requests.answerQuestion(.answer, answers: [.init(selected: [label])], forRequest: "q9")
        #expect(f.setup.model.lastAnswer != nil)

        let input = #"{"questions":[{"question":"\#(question)","header":"H","multiSelect":false,"options":[{"label":"\#(label)","description":"d"}]}]}"#
        let call = Self.line("d1", type: "assistant", message: #"{"role":"assistant","content":[{"type":"tool_use","id":"toolu_n","name":"AskUserQuestion","input":\#(input)}]}"#)
        let text = #"Your questions have been answered: \"\#(question)\"=\"\#(label)\". You can now continue with the user's answers in mind."#
        let result = Self.line("d2", type: "user", message: #"{"role":"user","content":[{"tool_use_id":"toolu_n","type":"tool_result","content":"\#(text)","is_error":false}]}"#)
        try await Self.append([call, result, Self.agentText("d3", "好,我照這個做")], to: f.setup)

        #expect(f.setup.model.lastAnswer == nil, "紀錄已帶出同樣答案,回音應收起")
    }
}
