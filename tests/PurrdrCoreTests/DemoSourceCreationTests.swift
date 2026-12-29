import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

@Suite("Demo 主機:新增專案、Bot、Bot 群組")
struct DemoSourceCreationTests {
    private let host = DemoHost(agentSource: .available)

    private var connection: HTTPSHostConnection {
        HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
    }

    private func bot(_ name: String, id: String) -> CreationRequest {
        .init(requestID: id, sourceID: "orca", item: .bot(.init(name: name, agent: "claude")))
    }

    @Test("沒有示範的對話來源就沒有這項能力")
    func withoutSource() async throws {
        #expect(try await DemoSourceCreator(host: DemoHost()).creationCatalog() == nil)
    }

    @Test("建出來的聊天出現在 Agent 列表,可以用它的參照打開")
    func createdChatIsListed() async throws {
        let creator = DemoSourceCreator(host: host)
        #expect(try await creator.creationCatalog()?.sources.first?.offers.map(\.kind) == ["project", "bot", "bot_group"])

        let result = try await creator.create(.init(
            requestID: "1", sourceID: "orca",
            item: .project(.init(location: .project(id: "garden"), workspace: .new, agent: "claude", firstMessage: "Water the beds."))))

        guard case .created(let paneID, true) = result else { Issue.record("\(result)"); return }
        let agent = try #require(try await connection.readSnapshot().agents.first { $0.paneID == paneID })
        #expect(agent.conversationReference != nil)
    }

    @Test("同一個識別碼重送只建一個")
    func idempotent() async throws {
        let creator = DemoSourceCreator(host: host)
        let first = try await creator.create(bot("Gardener", id: "1"))

        #expect(try await creator.create(bot("Gardener", id: "1")) == first)
        #expect(try await connection.readSnapshot().agents.filter { $0.paneID.hasPrefix("orca:new-") }.count == 1)
    }

    @Test("名字重複與不合規則")
    func nameRules() async throws {
        let creator = DemoSourceCreator(host: host)

        #expect(try await creator.create(bot("Night Watch", id: "1")) == .nameTaken)
        #expect(try await creator.create(bot("a/b", id: "2")) == .invalidName)
    }
}
