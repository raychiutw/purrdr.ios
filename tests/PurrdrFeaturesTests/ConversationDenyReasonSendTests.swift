import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 核准等待中,輸入列送出的文字當拒絕理由(#976,#900 剩餘項)。
/// 守分支:有無核准、有無 `deny_reason` 旗標、唯讀、離線、取消改回一般送出;
/// 並確認走拒絕理由時不經送出管線(撤回倒數、離線佇列、做完再送),一般送出的路徑不變。
@MainActor
@Suite("核准等待中的輸入列送出", .timeLimit(.minutes(1)))
struct ConversationDenyReasonSendTests {
    /// 腳本化的主機服務:能力、唯讀由測試決定,記下送出的核准回答。
    final class Host: AgentRequestHosting {
        let features: [String]
        let readOnly: Bool
        let delivered: Bool?
        let answers = Mutex<[PermissionChoice]>([])
        private let continuation = Mutex<AsyncThrowingStream<AgentRequestUpdate, any Error>.Continuation?>(nil)
        let subscribed = Mutex(false)

        init(features: [String] = ["agent_requests", "deny_reason"], readOnly: Bool = false, delivered: Bool? = nil) {
            self.features = features
            self.readOnly = readOnly
            self.delivered = delivered
        }

        func hostFeatures() async throws -> [String] { features }
        func isReadOnlyDevice() async throws -> Bool { readOnly }
        func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
            let (stream, continuation) = AsyncThrowingStream<AgentRequestUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscribed.withLock { $0 = true }
            return stream
        }
        func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt {
            answers.withLock { $0.append(choice) }
            return PermissionAnswerReceipt(reasonDelivered: delivered)
        }
        func answerQuestion(
            agentRequestID: String, action: HostServiceProtocol.QuestionAction,
            answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
        ) async throws -> HostServiceProtocol.QuestionAnswerResult {
            throw HostServiceError.unexpectedResponse
        }
        func push(_ update: AgentRequestUpdate) { continuation.withLock { $0 }?.yield(update) }
    }

    static let denyFeatures = ["agent_requests", "deny_reason"]

    static func permission(_ id: String = "a", pane: String = ConversationModelTests.paneID) -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: id, kind: .permission, paneId: pane, sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: "{}", options: []))
    }

    struct Fixture {
        let setup: ConversationSendTests.Setup
        let host: Host
        let requests: AgentRequestsModel
        let observing: Task<Void, Never>
    }

    /// 聊天開好、核准請求訂閱完成(`pending` 為空就沒有核准卡)。
    static func fixture(
        host: Host = Host(), pending: [HostServiceProtocol.AgentRequest]? = nil,
        make: ConversationSendTests.MakeModel? = nil
    ) async throws -> Fixture {
        let setup = try await ConversationSendTests.opened(make: make)
        let requests = AgentRequestsModel(host: host)
        setup.model.agentRequests = requests
        let observing = Task { await requests.observe() }
        for _ in 0..<500 where !host.subscribed.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        host.push(.snapshot(pending ?? [permission()]))
        for _ in 0..<500 where !requests.isLive { try? await Task.sleep(for: .milliseconds(10)) }
        return Fixture(setup: setup, host: host, requests: requests, observing: observing)
    }

    static func expectPlainSend(_ setup: ConversationSendTests.Setup) async {
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.snapshot())
        await setup.host.bridge.expect(ConversationSendTests.bridge, reply: ConversationSendTests.delivered)
    }

    // MARK: - 走拒絕理由

    @Test("核准等待中、主機有 deny_reason:輸入列的文字(去頭尾空白)當拒絕理由送出,不送給 Agent 當 prompt")
    func draftBecomesDenyReason() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        #expect(f.setup.model.sendsAsDenyReason)
        f.setup.model.draft = "  改用 rg  "

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 } == [.denyWithReason("改用 rg")])
        #expect(f.setup.model.draft.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).isEmpty)
        #expect(f.requests.board.cards.first?.resolution == .answered)
        #expect(f.setup.model.notice == nil)
    }

    @Test("理由含機密:擋下、什麼都不送、草稿留著、說明原因;沒有「仍要送出」")
    func secretReasonIsBlockedWithoutOverride() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        f.setup.model.draft = "用 password=hunter2hunter2 登入"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).isEmpty)
        #expect(f.setup.model.draft == "用 password=hunter2hunter2 登入")
        #expect(f.setup.model.notice == .denyReasonHasSecret)
        #expect(f.requests.board.cards.first?.isAwaiting == true)
    }

    @Test("主機回 message_delivered:false:卡片標成「已拒絕,但說明沒送到」,草稿清掉")
    func reasonNotDeliveredMarksCard() async throws {
        let f = try await Self.fixture(host: Host(delivered: false))
        defer { f.observing.cancel() }
        f.setup.model.draft = "改用 rg"

        await f.setup.model.send()

        #expect(f.requests.board.cards.first?.resolution == .deniedReasonNotDelivered)
        #expect(f.setup.model.draft.isEmpty)
    }

    @Test("取消「當作拒絕理由」:這張卡改回一般送出;下一張核准卡再回到拒絕理由")
    func cancelSendsPlainThenNextCardIsDenyAgain() async throws {
        let f = try await Self.fixture()
        defer { f.observing.cancel() }
        f.setup.model.cancelDenyReason()
        #expect(!f.setup.model.sendsAsDenyReason)
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "先別管這個,看一下 README"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).count == 1)

        f.host.push(.opened(Self.permission("b")))
        for _ in 0..<500 where f.requests.board.card(forPane: ConversationModelTests.paneID)?.id != "b" { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.setup.model.sendsAsDenyReason)
    }

    // MARK: - 維持現狀的分支

    @Test("沒有等待中的核准:輸入列行為完全不變(照一般 prompt 送出)")
    func noApprovalSendsPlain() async throws {
        let f = try await Self.fixture(pending: [])
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "整理 CSV"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).count == 1)
    }

    @Test("主機沒宣告 deny_reason:維持現狀,輸入列不改走拒絕理由")
    func noFlagSendsPlain() async throws {
        let f = try await Self.fixture(host: Host(features: ["agent_requests"]))
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "整理 CSV"

        await f.setup.model.send()

        #expect(f.host.answers.withLock { $0 }.isEmpty)
        #expect(await ConversationSendTests.promptRequests(f.setup).count == 1)
    }

    @Test("唯讀裝置:不走拒絕理由")
    func readOnlyDoesNotRoute() async throws {
        let f = try await Self.fixture(host: Host(readOnly: true))
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
    }

    @Test("核准請求的連線離線:不走拒絕理由")
    func offlineDoesNotRoute() async throws {
        let host = Host()
        let setup = try await ConversationSendTests.opened()
        let requests = AgentRequestsModel(host: host)
        setup.model.agentRequests = requests
        // 還沒訂閱成功(features 未知、視為不能答):沒有拒絕理由路徑。
        #expect(!setup.model.sendsAsDenyReason)
    }

    @Test("別的 Pane 的核准卡不影響這個聊天")
    func otherPaneCardDoesNotRoute() async throws {
        let f = try await Self.fixture(pending: [Self.permission(pane: "w9:p9")])
        defer { f.observing.cancel() }
        #expect(!f.setup.model.sendsAsDenyReason)
    }

    // MARK: - 送出管線不受影響

    @Test("走拒絕理由不經送出管線(撤回倒數不等待、做完再送不排隊);取消後的一般送出照常經過管線")
    func pipelineUntouched() async throws {
        let calls = Mutex(0)
        let step = SendStepClosure { prompt, _ in
            calls.withLock { $0 += 1 }
            return .proceed(prompt)
        }
        let f = try await Self.fixture { client, transcripts, drafts in
            ConversationModel(
                client: client, transcripts: transcripts, paneID: ConversationModelTests.paneID,
                knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(),
                clock: TestClock().clock, drafts: drafts, sendStages: SendStages(custom: [step]), sleep: RecordingSleeper().sleep)
        }
        defer { f.observing.cancel() }
        f.setup.model.draft = "改用 rg"

        await f.setup.model.send()
        #expect(calls.withLock { $0 } == 0)
        #expect(f.host.answers.withLock { $0 }.count == 1)

        // 一般送出(沒有核准卡的另一個聊天狀態:取消改回)仍經過管線。
        f.host.push(.opened(Self.permission("b")))
        for _ in 0..<500 where f.requests.board.card(forPane: ConversationModelTests.paneID)?.id != "b" { try? await Task.sleep(for: .milliseconds(10)) }
        f.setup.model.cancelDenyReason()
        await Self.expectPlainSend(f.setup)
        f.setup.model.draft = "一般訊息"
        await f.setup.model.send()
        #expect(calls.withLock { $0 } == 1)
    }
}
