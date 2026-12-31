import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 用量面板的 Context 那一格(#1742):其他對話來源的聊天、主機明確沒宣告 `agent_source_usage`、又沒有 Context,才請使用者更新主機服務。
@MainActor
@Suite("其他對話來源:Context 的更新提示")
struct SourceChatContextHintTests {
    typealias ReferenceHost = ConversationHostReferenceTests.ReferenceHost
    typealias Page = HostServiceProtocol.ConversationPage

    private static func polledModel(
        fromSource: Bool = true, advertising features: Set<HostServiceFeature>?, context: HostServiceProtocol.TranscriptContext? = nil
    ) async -> ConversationModel {
        let paneID = fromSource ? "n:chat-1" : "w1:p1"
        let agent = fromSource
            ? Agent(
                paneID: paneID, workspaceID: nil, kind: "claude", status: .idle, userTitle: "Seeds", conversationReference: "ref-1",
                source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read]))
            : Agent(paneID: paneID, workspaceID: "w1", kind: "claude", status: .idle, session: AgentSessionReference(kind: "id", value: "s1"))
        let fake = FakeHostConnection()
        await fake.setAdvertisedFeatures(features)
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        var page = Page(reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c")
        page.progress = context.map { .init(context: $0) }
        let host = ReferenceHost(base: fake, openPages: [page])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: paneID, knownSessionID: nil,
            cache: InMemoryConversationCache(), clock: TestClock().clock)
        await model.poll()
        return model
    }

    @Test("主機明確沒有這項能力:請更新主機服務", arguments: [Set<HostServiceFeature>(), [.pagedToolOutput]])
    func hostLacksSourceUsage(_ features: Set<HostServiceFeature>) async {
        let model = await Self.polledModel(advertising: features)

        #expect(model.contextNeedsHostServiceUpdate)
    }

    @Test("主機有這項能力,或還不知道:維持「還沒有回報」", arguments: [Set<HostServiceFeature>?.some([.agentSourceUsage]), nil])
    func supportedOrUnknown(_ features: Set<HostServiceFeature>?) async {
        let model = await Self.polledModel(advertising: features)

        #expect(!model.contextNeedsHostServiceUpdate)
    }

    @Test("herdr 的聊天不受影響")
    func herdrChat() async {
        let model = await Self.polledModel(fromSource: false, advertising: [])

        #expect(!model.contextNeedsHostServiceUpdate)
    }

    @Test("有 Context(有上限或只有 token 數):照常顯示,不提示", arguments: [Int?.some(200_000), nil])
    func hasContext(limit: Int?) async {
        let model = await Self.polledModel(advertising: [], context: .init(tokens: 1_000, limit: limit))

        #expect(model.contextUsage != nil)
        #expect(!model.contextNeedsHostServiceUpdate)
    }
}
