import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import SwiftUI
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
        /// 開著時 `answerPermission` 停住,由測試放行(明確指定兩次回答的交錯順序)。
        let holdsPermission = Mutex(false)
        let held = Mutex<[CheckedContinuation<Void, Never>]>([])
        func releaseHeld() {
            let waiting = held.withLock { waiting in defer { waiting = [] }; return waiting }
            for continuation in waiting { continuation.resume() }
        }
        func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt {
            if holdsPermission.withLock({ $0 }) {
                await withCheckedContinuation { continuation in held.withLock { $0.append(continuation) } }
            }
            return receipt.withLock { $0 }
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
        let announcements: Announcements
    }

    @MainActor
    final class Announcements {
        private(set) var count = 0
        func post() { count += 1 }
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
        let announcements = Announcements()
        let requests = AgentRequestsModel(host: host, haptics: { haptics }, announceSent: { announcements.post() })
        setup.model.agentRequests = requests
        let observing = Task { await requests.observe() }
        try await pollWhile(interval: .milliseconds(10)) { !host.subscribed.withLock({ $0 }) }
        host.push(.snapshot(pending))
        try await pollWhile(interval: .milliseconds(10)) { !requests.isLive }
        return Fixture(setup: setup, requests: requests, host: host, observing: observing, haptics: haptics, announcements: announcements)
    }

    /// 對話最底「需要你」那一列;沒有要顯示的東西就沒有這一列。
    static func promptRow(_ model: ConversationModel) -> ChatListRowContent? {
        ConversationListContentBuilder.make(model).rows[ChatListRowPlan.promptID]
    }

    #if os(macOS)
    @MainActor
    final class PostedAnnouncements {
        var messages: [AttributedString] = []
    }

    @Test("成員接線:答成功經環境的公告器送出高優先權公告,不被卡片收掉時的焦點移動打斷")
    func memberAnnouncesWithHighPriority() async throws {
        let host = Host()
        var capabilities = SSHHostAdapter(environment: HostAdaptersTests().environment()).capabilities(for: HostAdaptersTests.sshHost)
        capabilities.agentRequestHost = host
        let posted = PostedAnnouncements()
        var environment = HostMemberEnvironment.inert
        environment.announce = { posted.messages.append($0) }
        let member = HostMember(
            host: .host(HostAdaptersTests.sshHost.id), hostID: HostAdaptersTests.sshHost.id.uuidString, capabilities: capabilities,
            preferences: InMemoryChatPreferencesStore(), push: nil, environment: environment)
        let requests = try #require(member.agentRequests)
        let observing = Task { await requests.observe() }
        defer { observing.cancel() }
        try await pollWhile(interval: .milliseconds(10)) { !host.subscribed.withLock({ $0 }) }
        host.push(.snapshot([Self.permission("a")]))
        try await pollWhile(interval: .milliseconds(10)) { !requests.isLive }

        #expect(await requests.answer(.allowOnce, forPane: Self.paneID) == .sent)

        #expect(posted.messages.map { String($0.characters) } == [String(localized: "Reply sent")])
        #expect(posted.messages.first?.accessibilitySpeechAnnouncementPriority == .high)
    }
    #endif

    @Test("核准答成功:卡片與最底那一列都消失,只給一次成功觸覺")
    func answeredApprovalLeavesNothing() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        #expect(Self.promptRow(f.setup.model) != nil, "回答前要有核准卡")

        #expect(await f.requests.answer(.allowOnce, forPane: Self.paneID) == .sent)

        #expect(Self.promptRow(f.setup.model) == nil, "回答後最底不該留任何東西")
        #expect(f.haptics.played == [.success])
        #expect(f.announcements.count == 1, "VoiceOver 要得到等效的通知")
    }

    @Test("提問答成功:卡片與最底那一列都消失,只給一次成功觸覺")
    func answeredQuestionLeavesNothing() async throws {
        let f = try await Self.fixture(pending: [Self.question("q1")])
        defer { f.observing.cancel() }
        #expect(Self.promptRow(f.setup.model) != nil, "回答前要有提問卡")

        #expect(await f.requests.answerQuestion(.answer, answers: [.init(selected: ["甲"])], forRequest: "q1") == .adopted)

        #expect(Self.promptRow(f.setup.model) == nil, "回答後最底不該留任何東西")
        #expect(f.haptics.played == [.success])
        #expect(f.announcements.count == 1, "VoiceOver 要得到等效的通知")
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
        f.host.receipt.withLock { $0 = .init(outcome: .timedOut) }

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

    @Test(
        "取消與先討論不是送出答案:不給成功觸覺也不通知",
        arguments: [HostServiceProtocol.QuestionAction.cancel, .discuss])
    func cancelAndDiscussAreSilent(action: HostServiceProtocol.QuestionAction) async throws {
        let f = try await Self.fixture(pending: [Self.question("q1")])
        defer { f.observing.cancel() }

        #expect(await f.requests.answerQuestion(action, forRequest: "q1") == .adopted)

        #expect(f.haptics.played.isEmpty)
        #expect(f.announcements.count == 0)
    }

    @Test("主機的結束通知比回覆早到:仍給一次成功觸覺")
    func closedBeforeReceiptStillConfirms() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        f.host.holdsPermission.withLock { $0 = true }
        let answering = Task { await f.requests.answer(.allowOnce, forPane: Self.paneID) }
        try await pollWhile(interval: .milliseconds(10)) { f.host.held.withLock { $0.isEmpty } }
        f.host.push(.closed(id: "a", outcome: .answered))
        try await pollWhile(interval: .milliseconds(10)) { Self.promptRow(f.setup.model) != nil }
        f.host.releaseHeld()

        #expect(await answering.value == .sent)
        #expect(f.haptics.played == [.success])
        #expect(f.announcements.count == 1)
    }

    @Test("同一個請求在主機回覆前答了兩次:只確認一次")
    func sameRequestConfirmsOnce() async throws {
        let f = try await Self.fixture(pending: [Self.permission("a")])
        defer { f.observing.cancel() }
        f.host.holdsPermission.withLock { $0 = true }
        let first = Task { await f.requests.answer(.allowOnce, forPane: Self.paneID) }
        try await pollWhile(interval: .milliseconds(10)) { f.host.held.withLock { $0.count < 1 } }
        let second = Task { await f.requests.answer(.allowOnce, forPane: Self.paneID) }
        try await pollWhile(interval: .milliseconds(10)) { f.host.held.withLock { $0.count < 2 } }
        f.host.releaseHeld()

        #expect(await first.value == .sent)
        #expect(await second.value == .sent)
        #expect(f.haptics.played == [.success])
        #expect(f.announcements.count == 1)
    }

    @Test("對話紀錄裡的提問卡列出所選選項與自訂文字")
    func recordCardShowsChosenAnswers() {
        let result = QuestionResult(outcome: .answered, answers: [.init(question: "Q", selected: ["甲", "乙"], custom: "自訂")])
        #expect(QuestionResultLinesView.lines(for: result) == [.init(question: "Q", text: "甲, 乙, 自訂")])
    }
}
