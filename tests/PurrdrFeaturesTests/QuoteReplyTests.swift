import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 引用回覆接進聊天(#894,spec #888 A8):引用放進輸入列、要求輸入列取得焦點,送出時機密偵測仍看得到引用的文字。
@MainActor
@Suite("引用回覆:聊天")
struct QuoteReplyConversationTests {
    static func opened() -> (FakeHostConnection, ConversationModel) {
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: "w1:p6",
            knownSessionID: ConversationSendExpectationTests.session, cache: InMemoryConversationCache(),
            clock: ConversationClock(now: { Date(timeIntervalSince1970: 1_794_614_400) }))
        return (connection, model)
    }

    @Test("回覆(#1525):可以回覆的條件跟輸入框能不能用一致,不看草稿是不是空的")
    func canReplyFollowsComposerAvailability() async {
        let (connection, model) = Self.opened()
        #expect(!model.canReply, "還沒連上、沒有對象")
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()
        #expect(model.draft.isEmpty)
        #expect(model.canReply)

        let (readOnlyConnection, readOnlyModel) = Self.opened()
        await readOnlyConnection.setReadOnlyDevice(true)
        await readOnlyConnection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await readOnlyModel.poll()
        #expect(!readOnlyModel.canReply)
    }

    @Test("回覆(#1525):離線但知道對象(能排離線佇列)仍可回覆")
    func canReplyWhileOfflineWithQueue() async throws {
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore(), now: { Date(timeIntervalSince1970: 1_794_614_400) }, deliver: OfflineQueueTests.Deliveries().deliver)
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: "w1:p6",
            knownSessionID: ConversationSendExpectationTests.session, cache: InMemoryConversationCache(),
            clock: ConversationClock(now: { Date(timeIntervalSince1970: 1_794_614_400) }),
            sendStages: SendStages(offlineQueue: OfflineQueueStep(queue: queue)))
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()
        #expect(model.canReply)

        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await model.poll()
        #expect(model.isOffline)
        #expect(model.canQueueOffline)
        #expect(model.canReply, "離線排佇列:輸入框還能送,回覆也要在")
    }

    @Test("輸入列是空的:引用放進去,後面留一個空行給使用者打字")
    func quoteIntoEmptyDraft() {
        let (_, model) = Self.opened()
        model.quote("Line A\nLine B")
        #expect(model.draft == "> Line A\n> Line B\n\n")
    }

    @Test("輸入列已有文字:接在後面,中間隔一個空行")
    func quoteAfterExistingDraft() {
        let (_, model) = Self.opened()
        model.draft = "先看這個"
        model.quote("Line A")
        #expect(model.draft == "先看這個\n\n> Line A\n\n")
    }

    @Test("空白內容:輸入列不變、不要求焦點")
    func blankQuoteKeepsDraft() {
        let (_, model) = Self.opened()
        model.draft = "原文"
        let before = model.composerFocusRequest
        model.quote("  \n ")
        #expect(model.draft == "原文")
        #expect(model.composerFocusRequest == before)
    }

    @Test("引用後要求輸入列取得焦點(每次引用都遞增)")
    func quoteRequestsComposerFocus() {
        let (_, model) = Self.opened()
        let before = model.composerFocusRequest
        model.quote("A")
        #expect(model.composerFocusRequest == before + 1)
        model.quote("B")
        #expect(model.composerFocusRequest == before + 2)
    }

    @Test("送出:主機收到 `>` 引用加使用者接著打的文字")
    func sentTextIsQuotePlusReply() async throws {
        let (connection, model) = Self.opened()
        await connection.setChecksSendExpectations(true)
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await model.poll()
        await connection.expect(.snapshot, wire: ConversationSendExpectationTests.snapshot("idle"))
        await connection.stub(.agentPrompt)
        model.quote("Line A\nLine B")
        model.draft += "請改成第二種做法"

        await model.send()

        let sent = try await ConversationSendExpectationTests.params(of: "agent.prompt", in: connection)
        #expect(sent["text"] as? String == "> Line A\n> Line B\n\n請改成第二種做法")
    }

    @Test("引用的文字裡有像密鑰的內容:進送出管線時機密偵測仍看得到(行號含引用的行)")
    func secretCheckSeesQuotedText() async throws {
        let (_, model) = Self.opened()
        model.quote("設定檔寫了\ntoken 是 \(SecretCheckTests.token)")
        let check = SecretCheck()
        let outgoing = SendPipelineTests.prompt(model.draft)
        let pending = Task { await check.process(outgoing, clock: SendPipelineTests.clock()) }
        try await waitUntil(waitingFor: "機密偵測的確認畫面") { check.review != nil }
        #expect(check.review?.findings == [SecretFinding(kind: .gitHubToken, line: 2)])
        check.returnToEditing()
        _ = await pending.value
    }
}
