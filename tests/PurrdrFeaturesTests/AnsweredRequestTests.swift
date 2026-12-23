import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 核准與提問回答之後(#1593):對話最底不留任何回音,狀態只以主機回報為準;
/// 需要使用者知道的結果(理由沒送到、別處先答、逾時、無法確認)與 gone 照舊留在卡片上。
/// 答成功時給一次成功觸覺,卡片收掉不會看起來像沒送出。
@MainActor
@Suite("回答之後的聊天列表(整合)")
struct AnsweredRequestTests {
    static let paneID = ConversationModelTests.paneID

    final class Host: AgentRequestHosting {
        private let continuation = Mutex<AsyncThrowingStream<AgentRequestUpdate, any Error>.Continuation?>(nil)
        let subscribed = Mutex(false)
        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { feature.isAdvertised(in: ["agent_requests", "agent_questions", "deny_reason"]) }
        func isReadOnlyDevice() async throws -> Bool { false }
        func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
            let (stream, continuation) = AsyncThrowingStream<AgentRequestUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscribed.withLock { $0 = true }
            return stream
        }
        /// 下一次回答主機怎麼回(預設成功)。
        let receipt = Mutex(PermissionAnswerReceipt())
        let questionOutcome = Mutex(HostServiceProtocol.QuestionOutcome.adopted)
        func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt {
            receipt.withLock { $0 }
        }
        func answerQuestion(
            agentRequestID: String, action: HostServiceProtocol.QuestionAction,
            answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
        ) async throws -> HostServiceProtocol.QuestionAnswerResult {
            .init(requestId: "r", agentRequestId: agentRequestID, outcome: questionOutcome.withLock { $0 }, actualAnswers: nil, leftoverInput: nil)
        }
        func push(_ update: AgentRequestUpdate) { continuation.withLock { $0 }?.yield(update) }
    }

    struct Fixture {
        let setup: ConversationSetup.Setup
        let requests: AgentRequestsModel
        let host: Host
        let observing: Task<Void, Never>
        let haptics: ConversationSetup.RecordingHaptics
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
        // 走完進入聊天的準備,列表才會收到內容(#941)。
        let setup = try ConversationSetup.setup()
        setup.model.beginOpen()
        await setup.model.restoreFromCache()
        await setup.host.bridge.expect(ConversationSetup.bridge, reply: ConversationSendTests.snapshot())
        await setup.model.poll()
        setup.clock.advance(by: 0.15)
        setup.model.openTick()
        let host = Host()
        let haptics = ConversationSetup.RecordingHaptics()
        let requests = AgentRequestsModel(host: host, haptics: { haptics })
        setup.model.agentRequests = requests
        let observing = Task { await requests.observe() }
        await pollWhile(interval: .milliseconds(10)) { !host.subscribed.withLock({ $0 }) }
        host.push(.snapshot(pending))
        await pollWhile(interval: .milliseconds(10)) { !requests.isLive }
        return Fixture(setup: setup, requests: requests, host: host, observing: observing, haptics: haptics)
    }

    /// 對話最底「需要你」那一列;沒有要顯示的東西就沒有這一列。
    static func promptRow(_ model: ConversationModel) -> ChatListRowContent? {
        ConversationListContentBuilder.make(model).rows[ChatListRowPlan.promptID]
    }

    @Test("核准答成功:卡片與最底那一列都消失,只給一次成功觸覺")
    func answeredApprovalLeavesNothing() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        #expect(Self.promptRow(f.setup.model) != nil, "回答前要有核准卡")

        #expect(await f.requests.answer(.allowOnce, forPane: Self.paneID) == .sent)

        #expect(Self.promptRow(f.setup.model) == nil, "回答後最底不該留任何東西")
        #expect(f.haptics.played == [.success])
    }

    @Test("提問答成功:卡片與最底那一列都消失,只給一次成功觸覺")
    func answeredQuestionLeavesNothing() async throws {
        let f = try await Self.fixture(pending: [Self.question("q1")])
        defer { f.observing.cancel() }
        #expect(Self.promptRow(f.setup.model) != nil, "回答前要有提問卡")

        #expect(await f.requests.answerQuestion(.answer, answers: [.init(selected: ["甲"])], forRequest: "q1") == .adopted)

        #expect(Self.promptRow(f.setup.model) == nil, "回答後最底不該留任何東西")
        #expect(f.haptics.played == [.success])
    }

    @Test("理由沒送到:卡片留著說明,不給成功觸覺")
    func undeliveredReasonKeepsCard() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        f.host.receipt.withLock { $0 = .init(reasonDelivered: false) }

        #expect(await f.requests.answer(.denyWithReason("太危險"), forPane: Self.paneID) == .sentReasonNotDelivered)

        #expect(Self.promptRow(f.setup.model) != nil)
        #expect(f.haptics.played.isEmpty)
    }

    @Test("主機沒確認(逾時):卡片留著說明,不給成功觸覺")
    func timedOutApprovalKeepsCard() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        f.host.receipt.withLock { $0 = .init(timedOut: true) }

        #expect(await f.requests.answer(.allowOnce, forPane: Self.paneID) == .timedOut)

        #expect(Self.promptRow(f.setup.model) != nil)
        #expect(f.haptics.played.isEmpty)
    }

    @Test(
        "提問的別處先答、gone、無法確認:卡片留著說明,不給成功觸覺",
        arguments: [HostServiceProtocol.QuestionOutcome.answeredElsewhere, .gone, .unconfirmed])
    func explainedQuestionOutcomesKeepCard(outcome: HostServiceProtocol.QuestionOutcome) async throws {
        let f = try await Self.fixture(pending: [Self.question("q1")])
        defer { f.observing.cancel() }
        f.host.questionOutcome.withLock { $0 = outcome }

        _ = await f.requests.answerQuestion(.answer, answers: [.init(selected: ["甲"])], forRequest: "q1")

        #expect(Self.promptRow(f.setup.model) != nil)
        #expect(f.haptics.played.isEmpty)
    }

    @Test("對話紀錄裡的提問卡列出所選選項與自訂文字")
    func recordCardShowsChosenAnswers() {
        let result = QuestionResult(outcome: .answered, answers: [.init(question: "Q", selected: ["甲", "乙"], custom: "自訂")])
        #expect(QuestionResultLinesView.lines(for: result) == [.init(question: "Q", text: "甲, 乙, 自訂")])
    }
}
