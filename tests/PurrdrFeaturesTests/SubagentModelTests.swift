import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Subagent 畫面(行為規格 F10「Subagent 畫面」、R-W02、R-W04):路徑與父紀錄的委派訊息由主機算(`conversation.subagent`),
/// 內容經聊天通道開啟(`conversation.open`),之後帶游標拿增量。
@MainActor
@Suite("Subagent 畫面")
struct SubagentModelTests {
    typealias Page = HostServiceProtocol.ConversationPage
    typealias SubagentResult = HostServiceProtocol.ConversationSubagentResult

    nonisolated static let parent = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000002.jsonl"
    nonisolated static let folder = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000002"
    nonisolated static let subagentPath = folder + "/subagents/agent-a1.jsonl"

    nonisolated static func message(_ id: String, _ role: String, _ text: String) -> String {
        #"{"id":"\#(id)","role":"\#(role)","isSidechain":true,"parts":[{"type":"text","text":"\#(text)"}]}"#
    }

    /// 父紀錄裡的 subagent 委派呼叫與完成的任務通知。
    nonisolated static let delegationCall =
        #"{"id":"d1","role":"assistant","isSidechain":false,"parts":[{"type":"delegation","kind":"subagent","callId":"toolu_1","title":"Compare","agentType":"general-purpose","isBackground":true}]}"#
    nonisolated static let completedNotification =
        #"{"id":"n1","role":"user","isSidechain":false,"parts":[{"type":"taskNotification","callId":"toolu_1","taskId":"a1","status":"completed","summary":"完成"}]}"#

    static func card(status: DelegationStatus = .running) -> SubagentCard {
        SubagentCard(
            id: "card", callID: "toolu_1", title: "Compare two CSV parsing libraries", agentType: "general-purpose", isBackground: true, status: status)
    }

    /// 腳本化的聊天通道:subagent 結果與開啟頁由測試給,記下每次開啟的游標。
    actor ScriptedChannel: ForwardingHostConnection, ConversationPreviewReading {
        nonisolated let base: any HostConnection = FailingHostConnection(error: TranscriptReadError.absent)
        var subagent: SubagentResult
        var snapshot: Page
        var increments: [Page] = []
        private(set) var openedCursors: [String?] = []
        private(set) var closedStreams: [String] = []
        private(set) var subagentRequests = 0

        init(subagent: SubagentResult, snapshot: Page = Page(reset: true, messages: [], cursor: "c0")) {
            self.subagent = subagent
            self.snapshot = snapshot
        }

        func setSubagent(_ result: SubagentResult) { subagent = result }
        func setIncrements(_ pages: [Page]) { increments = pages }

        func openConversation(_ location: ConversationLocation, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
            openedCursors.append(cursor)
            let page = cursor == nil ? snapshot : (increments.isEmpty ? Page(reset: false, messages: [], cursor: cursor) : increments.removeFirst())
            let (updates, _) = AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.makeStream()
            return ConversationStream(streamID: "s", page: page, ended: nil, updates: updates)
        }

        func closeConversation(streamID: String) async { closedStreams.append(streamID) }

        func readOlderConversation(_ location: ConversationLocation, cursor: String, limit: Int, maxBytes: Int?) async throws -> Page {
            throw FakeHostConnectionError.unsupported
        }

        func readConversationPreviews(_ entries: [HostServiceProtocol.TranscriptPreviewEntry]) async throws -> [HostServiceProtocol.ConversationPreview] {
            throw FakeHostConnectionError.unsupported
        }

        func readConversationSubagent(
            path: String, callID: String, agentID: String?, knownChecksum: String?
        ) async throws -> SubagentResult {
            subagentRequests += 1
            return knownChecksum == subagent.checksum ? SubagentResult(requestId: "t", subagentPath: subagent.subagentPath, checksum: subagent.checksum) : subagent
        }

        func conversationPreviewReadings(of requests: [PreviewRequest]) async throws -> [String: PreviewReading] { [:] }

        func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
            throw FakeHostConnectionError.unsupported
        }

        func readWorkflowRun(
            sessionFolder: String, runID: String, knownChecksum: String?
        ) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult { throw FakeHostConnectionError.unsupported }
    }

    static func found(messages: [String]? = nil) -> SubagentResult {
        SubagentResult(requestId: "t", subagentPath: subagentPath, checksum: "s1", messages: messages)
    }

    static let firstPage = Page(
        reset: true, messages: [message("m1", "user", "Compare the two CSV libraries."), message("m2", "assistant", "Library A is faster.")],
        cursor: "c1")

    @Test("依呼叫 id 向主機問路徑,以聊天通道讀出內容;subagent 的訊息都是 sidechain,一律顯示")
    func opensSubagentTranscript() async throws {
        let channel = ScriptedChannel(subagent: Self.found(), snapshot: Self.firstPage)
        let model = SubagentModel(transcripts: TranscriptReader(connection: channel), parentTranscript: Self.parent, card: Self.card())

        await model.poll()

        #expect(model.phase == .ready)
        guard case .user(let bubble) = model.items.first else {
            Issue.record("第一列應是 subagent 收到的指示")
            return
        }
        #expect(bubble.text == "Compare the two CSV libraries.")
        #expect(model.items.count == 2)
        #expect(model.title == "Compare two CSV parsing libraries")
        #expect(model.subtitle == "general-purpose")
        #expect(await channel.openedCursors == [nil])
        #expect(await channel.closedStreams == ["s"], "這個畫面自己輪詢,不留長駐串流")
    }

    @Test("之後的輪詢帶主機給的游標,只拿增量接在後面;同 id 以新的為準")
    func laterPollsCarryTheCursor() async throws {
        let channel = ScriptedChannel(subagent: Self.found(), snapshot: Self.firstPage)
        let model = SubagentModel(transcripts: TranscriptReader(connection: channel), parentTranscript: Self.parent, card: Self.card())
        await model.poll()
        await channel.setIncrements([Page(reset: false, messages: [Self.message("m3", "assistant", "Done."), Self.message("m2", "assistant", "Library A is much faster.")], cursor: "c2")])

        await model.poll()

        #expect(await channel.openedCursors == [nil, "c1"])
        #expect(model.items.count == 3)
    }

    @Test("主機游標失效回快照(reset):整份換上")
    func resetPageReplacesEverything() async throws {
        let channel = ScriptedChannel(subagent: Self.found(), snapshot: Self.firstPage)
        let model = SubagentModel(transcripts: TranscriptReader(connection: channel), parentTranscript: Self.parent, card: Self.card())
        await model.poll()
        await channel.setIncrements([Page(reset: true, messages: [Self.message("x1", "user", "重新開始")], cursor: "c9")])

        await model.poll()

        #expect(model.items.count == 1)
    }

    @Test("執行中主機還沒有檔案是「啟動中」,之後找到;結束後找不到是「不在這台主機」")
    func startingThenFound() async throws {
        let channel = ScriptedChannel(subagent: SubagentResult(requestId: "t", checksum: "s0"), snapshot: Self.firstPage)
        let model = SubagentModel(transcripts: TranscriptReader(connection: channel), parentTranscript: Self.parent, card: Self.card())
        await model.poll()
        #expect(model.phase == .starting)

        await channel.setSubagent(Self.found())
        await model.poll()
        #expect(model.phase == .ready)

        let doneChannel = ScriptedChannel(subagent: SubagentResult(requestId: "t", checksum: "s0"))
        let done = SubagentModel(transcripts: TranscriptReader(connection: doneChannel), parentTranscript: Self.parent, card: Self.card(status: .completed))
        await done.poll()
        #expect(done.phase == .notOnHost)
    }

    /// R-W04:父聊天被蓋住時停止輪詢,卡片學不到結束,所以畫面自己向主機問父對話紀錄。
    @Test("結束偵測:主機回的父紀錄委派訊息(任務通知)讓狀態變完成;checksum 沒變時不重算")
    func detectsEndFromParentTranscript() async throws {
        let channel = ScriptedChannel(subagent: SubagentResult(requestId: "t", subagentPath: Self.subagentPath, checksum: "s1", messages: [Self.delegationCall]))
        let model = SubagentModel(transcripts: TranscriptReader(connection: channel), parentTranscript: Self.parent, card: Self.card())

        await model.checkEnd()
        #expect(model.status == .running)

        await channel.setSubagent(SubagentResult(requestId: "t", subagentPath: Self.subagentPath, checksum: "s2", messages: [Self.delegationCall, Self.completedNotification]))
        await model.checkEnd()
        #expect(model.status == .completed)
    }

    @Test("workflow 裡的 agent:直接以路徑讀,不問主機找檔案")
    func workflowAgentByPath() async throws {
        let channel = ScriptedChannel(subagent: SubagentResult(requestId: "t", checksum: "x"), snapshot: Self.firstPage)
        let model = SubagentModel(
            transcripts: TranscriptReader(connection: channel), transcriptPath: Self.subagentPath, title: "links", subtitle: nil, status: .completed)

        await model.poll()

        #expect(model.phase == .ready)
        #expect(model.items.count == 2)
        #expect(await channel.subagentRequests == 0)
    }

    @Test("主機服務太舊(沒有聊天通道能力):顯示需要更新主機服務,不退回舊讀法")
    func outdatedHostServiceShowsUpdateNeeded() async throws {
        let connection = FailingHostConnection(error: TranscriptReadError.absent)
        let model = SubagentModel(transcripts: TranscriptReader(connection: connection), parentTranscript: Self.parent, card: Self.card())

        await model.poll()

        guard case .unavailable(let reason) = model.phase else {
            Issue.record("expected unavailable, got \(model.phase)")
            return
        }
        #expect(!reason.isEmpty)
    }

    // MARK: - 畫面入口(用錄製的對話紀錄)

    static let lines = Fixtures.transcriptLines("delegation.jsonl")

    static func fixtureCard(_ indices: [Int]) -> SubagentCard {
        let items = Conversation.items(from: indices.map { lines[$0] }.flatMap(HostSideClaudeTranscript.messages(in:)))
        for case .subagent(let card) in items { return card }
        fatalError("沒有 subagent 卡")
    }

    @Test("箭頭：還沒有 session 資料夾(對話紀錄未定位)或卡片沒有呼叫 id 時不能開;workflow 卡與畫面共用同一個進度 model")
    func openingRequiresFolderAndCallID() async throws {
        let setup = try ConversationModelTests.setup(transcript: Fixtures.transcript("delegation.jsonl"))
        let card = Self.fixtureCard([0, 1])
        #expect(setup.model.subagentModel(for: card) == nil)

        await setup.host.bridge.expect(ConversationModelTests.bridge, reply: ConversationModelTests.snapshot())
        await setup.model.poll()

        #expect(setup.model.subagentModel(for: card) != nil)
        var noCall = card
        noCall.callID = nil
        #expect(setup.model.subagentModel(for: noCall) == nil)

        let workflow = WorkflowCard(id: "w", callID: "toolu_demo_w1", name: "release-review", runID: "wf_demo01")
        let first = try #require(setup.model.workflowModel(for: workflow))
        #expect(setup.model.workflowModel(for: workflow) === first)
    }
}
