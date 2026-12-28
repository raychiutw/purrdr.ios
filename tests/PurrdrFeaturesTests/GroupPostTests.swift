import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 從手機在群組發言(#1698):送出前說明整個群組都看得到,不能送時說明原因;只看主機給的能力與群組名稱。
@MainActor
@Suite("在群組發言")
struct GroupPostTests {
    private nonisolated static func agent(
        _ capabilities: Set<ConversationCapability>, group: String? = "Seed Team", status: AgentStatus = .idle
    ) -> Agent {
        Agent(
            paneID: "n:chat-1", workspaceID: nil, kind: "claude", status: status, conversationReference: "ref-1",
            source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities, groupName: group))
    }

    private static func model(_ agent: Agent, isReadOnly: Bool = false) async -> (model: ConversationModel, fake: FakeHostConnection) {
        let fake = FakeHostConnection()
        await fake.setReadOnlyDevice(isReadOnly)
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let host = ConversationHostReferenceTests.ReferenceHost(base: fake, openPages: [page])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: "n:chat-1", knownSessionID: nil,
            cache: InMemoryConversationCache(), clock: TestClock().clock)
        await model.poll()
        return (model, fake)
    }

    @Test("群組聊天:提示與說明寫明群組,沒有附件", arguments: ["Seed Team", nil])
    func saysTheWholeGroupSeesIt(_ group: String?) async {
        let model = await Self.model(Self.agent([.read, .postToGroup], group: group)).model

        #expect(model.groupPost == GroupPost(name: group))
        #expect(model.placeholderKind == .group(group))
        #expect(!model.canAttachFiles && !model.canAttachImages && !model.canAttachVideos)
        #expect(model.sendLock == nil)
        model.draft = "Add basil"
        #expect(model.canSend)
    }

    @Test("只傳給這個 Agent 的聊天沒有群組說明,即使主機回報了群組名稱")
    func directChat() async {
        let model = await Self.model(Self.agent([.read, .send])).model

        #expect(model.groupPost == nil)
        #expect(model.placeholderKind == .message)
        #expect(model.sendLock == nil)
    }

    struct LockCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var agent: Agent
        var isReadOnly = false
        var expected: SendLock?
    }

    nonisolated static let locks: [LockCase] = [
        .init(testDescription: "群組不能從手機發言", agent: agent([.read, .stop]), expected: .group(name: "Seed Team", source: "Nimbus")),
        .init(testDescription: "主機沒說是群組(例如主機服務太舊)", agent: agent([.read, .stop], group: nil), expected: .chat(source: "Nimbus")),
        .init(testDescription: "唯讀裝置另有說明", agent: agent([.read, .postToGroup]), isReadOnly: true, expected: nil),
        .init(testDescription: "可以在終端機打字", agent: agent([.read, .terminal], group: nil), expected: nil),
        .init(testDescription: "來源現在不能用:畫面另有說明", agent: agent([]), expected: nil),
    ]

    @Test("不能送時說明原因", arguments: locks)
    func explainsWhyItCannotSend(_ row: LockCase) async {
        let model = await Self.model(row.agent, isReadOnly: row.isReadOnly).model

        #expect(model.sendLock == row.expected)
        #expect(!model.features.composer)
        #expect(model.groupPost == nil)
    }

    @Test("群組沒有收下:用群組的說明,文字留在輸入框", arguments: [(AgentStatus.idle, SendNotice.groupRefused), (.blocked, .needsAnswer)])
    func refused(_ status: AgentStatus, _ notice: SendNotice) async {
        let setup = await Self.model(Self.agent([.read, .postToGroup]))
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.agent([.read, .postToGroup])]))
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.agent([.read, .postToGroup], status: status)]))
        await setup.fake.stub(.agentPrompt, failure: HerdrError.herdr(code: "agent_action_refused", message: "raw"))
        setup.model.draft = "Add basil"

        await setup.model.send()

        #expect(setup.model.notice == notice)
        #expect(setup.model.draft == "Add basil")
    }

    @Test("送出前群組變更了:用群組的說明,文字留在輸入框")
    func groupChanged() async {
        let setup = await Self.model(Self.agent([.read, .postToGroup]))
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.agent([.read, .postToGroup])]))
        await setup.fake.stub(.agentPrompt, failure: HostServiceError.paneChanged)
        setup.model.draft = "Add basil"

        await setup.model.send()

        #expect(setup.model.notice == .groupRefused)
        #expect(setup.model.draft == "Add basil")
    }

    @Test("無法確認有沒有貼上:訊息留在對話裡標示失敗,只送一次,不放回輸入框以免重複貼到群組")
    func unproven() async {
        let setup = await Self.model(Self.agent([.read, .postToGroup]))
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.agent([.read, .postToGroup])]))
        await setup.fake.stub(.agentPrompt, failure: HostRequestOutcomeUnknown(cause: HostActionUnproven()))
        setup.model.draft = "Add basil"

        await setup.model.send()

        #expect(setup.model.notice == .unconfirmed(.unproven))
        #expect(setup.model.echoes.map(\.text) == ["Add basil"])
        #expect(setup.model.echoes.map(\.state) == [.failed(.unconfirmed(.unproven))])
        #expect(setup.model.draft.isEmpty)
        #expect(await setup.fake.promptKeys.count == 1)
    }
}
