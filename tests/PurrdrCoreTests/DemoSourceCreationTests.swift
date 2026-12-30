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

    private func project(_ message: String? = nil, opening: CreationOpening = .chat) -> CreationRequest {
        .init(requestID: "p", sourceID: "orca", item: .project(.init(
            projectID: "garden", workspace: .new(name: "beds"), agent: "claude", opening: opening, firstMessage: message)))
    }

    private func createdAgent(_ result: CreationResult) async throws -> Agent {
        guard case .created(let paneID?, _, _) = result else { throw CreationNotSent(.unreachable) }
        return try #require(try await connection.readSnapshot().agents.first { $0.paneID == paneID })
    }

    @Test("沒有示範的對話來源就沒有這項能力")
    func withoutSource() async throws {
        let plain = HTTPSHostConnection(transport: DemoHostServiceTransport(host: DemoHost()), deviceToken: { "demo-device-token" })

        #expect(try await plain.creationCatalog() == nil)
    }

    @Test("能新增三種;專案、選項與 Bot 名單都問得到")
    func catalogAndOptions() async throws {
        let creator = connection

        #expect(try await creator.creationCatalog()?.sources.first?.offers.map(\.kind) == [.project, .bot, .botGroup])
        #expect(try await creator.creationProjects(sourceID: "orca").map(\.id) == ["garden", "ledger"])
        let options = try await creator.creationOptions(.init(sourceID: "orca", kind: .project, agent: "claude"))
        #expect(options.defaultAgent == "claude" && options.choices?.models?.map(\.value) == ["opus", "haiku"])
        #expect(try await creator.creationOptions(.init(sourceID: "orca", kind: .botGroup)).bots.map(\.id) == ["docs", "release", "watch"])
    }

    @Test("加入資料夾成專案,重送回同一個;家目錄外不行")
    func addProject() async throws {
        let creator = connection

        let first = try await creator.addCreationProject(sourceID: "orca", path: "/Users/demo/beds")

        #expect(first == .added(projectID: "beds"))
        #expect(try await creator.addCreationProject(sourceID: "orca", path: "/Users/demo/beds") == first)
        #expect(try await creator.addCreationProject(sourceID: "orca", path: "/etc") == .refused(.folderNotAllowed))
    }

    @Test("建出來的聊天出現在 Agent 列表,可以用它的參照打開")
    func createdChatIsListed() async throws {
        let agent = try await createdAgent(try await connection.create(project("Water the beds.")))

        #expect(agent.conversationReference != nil)
    }

    @Test("同一個識別碼重送只建一個")
    func idempotent() async throws {
        let creator = connection
        let first = try await creator.create(bot("Gardener", id: "1"))

        #expect(try await creator.create(bot("Gardener", id: "1")) == first)
        #expect(try await creator.readSnapshot().agents.filter { $0.paneID.hasPrefix("orca:new-") }.count == 1)
    }

    @Test("名字重複與不合規則")
    func nameRules() async throws {
        let creator = connection

        #expect(try await creator.create(bot("Night Watch", id: "1")) == .refused(.nameTaken))
        #expect(try await creator.create(bot("a/b", id: "2")) == .refused(.invalidName))
    }

    @Test("群組可以貼訊息,工作中可以停止")
    func groupPostAndStop() async throws {
        let result = try await connection.create(.init(
            requestID: "g", sourceID: "orca", item: .botGroup(.init(name: "Crew", botIDs: ["docs"]))))
        let agent = try await createdAgent(result)
        #expect(agent.source?.capabilities.contains(.postToGroup) == true)
        #expect(agent.source?.capabilities.contains(.stop) == true)

        let sender = connection
        _ = try await sender.sendPrompt(target: agent.paneID, text: "hello", wait: nil, expecting: .none)
        #expect(try await createdAgent(result).status == .working)
        _ = try await sender.stopAgent(paneID: agent.paneID, target: .turn, expecting: .none)

        #expect(try await createdAgent(result).status == .idle)
    }

    @Test("打開方式選命令列:只有終端機,沒有對話")
    func terminalMode() async throws {
        let agent = try await createdAgent(try await connection.create(project(opening: .terminal)))

        #expect(agent.source?.capabilities == [.terminal])
        #expect(agent.conversationReference == nil)
    }

    @Test("示範第一則訊息沒送到")
    func lostFirstMessage() async throws {
        let result = try await connection.create(project("Please lose this one"))

        guard case .created(_, .notDelivered, _) = result else { Issue.record("\(result)"); return }
    }
}
