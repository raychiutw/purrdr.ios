import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 不經 herdr 的對話來源(#1599、#1601):協定對應、讀取目標與「沒有 Workspace／Tab」。
@Suite("其他對話來源:協定與讀取目標")
struct AgentSourceTests {
    /// 以同步來的協定範例當 `agents.list` 的回覆。
    private static func host(_ example: String, features: [String] = ["agent_sources"]) throws -> InMemoryHostService {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/examples/\(example).json")
        guard case .agentsListResult(let result) = try JSONDecoder().decode(
            HostServiceProtocol.ServerMessage.self, from: Data(contentsOf: url))
        else { throw HostServiceError.unexpectedResponse }
        return InMemoryHostService(features: features) { message in
            guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            var reply = result
            reply.requestId = request.requestId
            return [.agentsListResult(reply)]
        }
    }

    @Test("握手表明看得懂多來源")
    func helloAcceptsAgentSources() async throws {
        let host = try Self.host("server.agents-list-result", features: [])
        _ = try await host.connection().readSnapshot()

        guard case .hello(let hello) = host.received.first else { Issue.record("第一則不是 hello"); return }
        #expect(hello.acceptsAgentSources == true)
        #expect(hello.acceptsAgentMessages == true)
        // 沒宣告的話主機不列 agent_source_controls,也不回 next_turn 與 model_options(#1712)。
        #expect(hello.acceptsAgentSourceControls == true)
    }

    @Test("來源的 Agent 帶名稱、能力與參照,沒有 Workspace 與 Tab;herdr 的 Agent 不變")
    func mapsSourceAgents() async throws {
        let snapshot = try await Self.host("server.agents-list-result-agent-sources").connection().readSnapshot()

        let herdr = try #require(snapshot.agents.first { $0.paneID == "w1:p6" })
        #expect(herdr.source == nil)
        #expect(herdr.workspaceID == "w1")
        #expect(herdr.tabID == "w1:t6")

        let chat = try #require(snapshot.agents.first { $0.paneID == "orca:chat-7f3a" })
        #expect(chat.source == ConversationSource(id: "orca", name: "Orca", capabilities: [.read, .send, .answer, .stop]))
        #expect(chat.conversationReference == "9f2c4be07d1a4c55b0e6a1d3c8f7e204")
        #expect(chat.workspaceID == nil)
        #expect(chat.tabID == nil)
        #expect(chat.placement == .tabless(paneID: "orca:chat-7f3a"))
        #expect(herdr.placement == .workspace("w1"))

        let terminal = try #require(snapshot.agents.first { $0.paneID == "orca:pane-2" })
        #expect(terminal.source?.capabilities == [.terminal])
        #expect(snapshot.siblings(of: terminal).map(\.paneID) == ["orca:pane-2"])
        #expect(snapshot.siblings(of: chat).map(\.paneID) == ["orca:chat-7f3a"])
    }

    @Test("群組的對話帶群組名稱與「在群組發言」,不是「送訊息」;其他對話沒有群組")
    func mapsGroupMember() async throws {
        let snapshot = try await Self.host("server.agents-list-result-agent-sources").connection().readSnapshot()

        let member = try #require(snapshot.agents.first { $0.source?.groupName != nil })
        #expect(member.source?.capabilities.contains(.postToGroup) == true)
        #expect(member.source?.capabilities.contains(.send) == false)
        #expect(snapshot.agents.first { $0.paneID == "orca:chat-7f3a" }?.source?.groupName == nil)
    }

    @Test("沒有 herdr 但有其他可用來源:照常回清單")
    func listsSourcesWithoutHerdr() async throws {
        let snapshot = try await Self.host("server.agents-list-result-agent-sources-without-herdr").connection().readSnapshot()

        #expect(snapshot.agents.map(\.paneID) == ["orca:chat-7f3a"])
        #expect(snapshot.herdrUnreadiness == .notInstalled)
    }

    @Test("沒有 herdr 也沒有可用來源:照舊是 herdr 還沒準備好")
    func noHerdrAndNoSource() async throws {
        let host = InMemoryHostService(features: ["agent_sources"]) { message in
            guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.agentsListResult(.init(
                requestId: request.requestId, workspaces: [], agents: [],
                agentSources: [.init(id: "x", name: "X", state: .notRunning)], herdrState: .notInstalled))]
        }

        let client = HerdrClient(connection: host.connection())
        await #expect(throws: HostServiceError.herdrUnavailable(.notInstalled)) { try await client.snapshot() }
        // 要看來源狀態的呼叫端照主機回的拿。
        #expect(try await client.hostSnapshot().agentSources == [AgentSourceStatus(id: "x", name: "X", state: .notRunning)])
    }

    private static func agent(
        _ source: ConversationSource?, reference: String? = "ref-1", session: String? = "0000-1", kind: String = "claude"
    ) -> Agent {
        Agent(
            paneID: "x:1", workspaceID: source == nil ? "w1" : nil, kind: kind, status: .idle, cwd: "/Users/demo/p",
            session: session.map { AgentSessionReference(kind: "id", value: $0) }, conversationReference: reference, source: source)
    }

    private static func source(_ capabilities: Set<ConversationCapability>) -> ConversationSource {
        ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities)
    }

    @Test("來源的對話只用主機給的參照讀", arguments: ["claude", "nimbus-agent", ""])
    func readsByReference(_ kind: String) {
        let target = Self.agent(Self.source([.read]), kind: kind).transcriptTarget

        #expect(target?.source == .hostReference("ref-1"))
        #expect(target?.key == .session("0000-1"))
    }

    @Test("來源的對話沒有 session 也讀得到;鍵是 Pane,不是能釘選的 session")
    func readsWithoutSession() {
        let agent = Self.agent(Self.source([.read]), session: nil)

        #expect(agent.transcriptTarget?.key == .pane("x:1"))
        #expect(agent.sessionID == nil)
    }

    @Test("來源的對話讀不了時絕不退回用 session id 找檔案", arguments: [
        (Set<ConversationCapability>(), "ref-1"), ([.send, .terminal], "ref-1"), ([.read], nil), ([.read], ""),
    ] as [(Set<ConversationCapability>, String?)])
    func neverLocatesForSources(_ capabilities: Set<ConversationCapability>, _ reference: String?) {
        #expect(Self.agent(Self.source(capabilities), reference: reference).transcriptTarget == nil)
    }
}
