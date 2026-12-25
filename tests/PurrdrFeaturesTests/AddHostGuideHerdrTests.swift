import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的「還差一步」(#1580):主機先存好,herdr 好了才到完成頁。
@MainActor
@Suite("新增主機引導：還差一步")
struct AddHostGuideHerdrTests {
    /// 存好一台 SSH 主機(沒有接主機服務安裝器,直接到「還差一步」)。
    static func savedGuide(
        _ setup: FakeHerdrSetupHost?, agents: Set<AgentID> = [AgentID(herdrName: "claude")], store: MemoryHostStore = MemoryHostStore(),
        sleeper: SteppingSleeper = SteppingSleeper()
    ) async throws -> (AddHostGuideModel, HostConfiguration) {
        let model = AddHostGuideModelTests.model(store: store, factory: ChannelFactory(await HostEditorModelTests.healthyHost()))
        model.attachHerdrSetup { _ in
            setup.map { HerdrSetupModel(host: $0, installedAgents: { agents }, sleep: sleeper.sleep) }
        }
        AddHostGuideModelTests.atDetails(model)
        await model.testConnection()
        let host = try #require(model.save())
        return (model, host)
    }

    @Test("herdr 本來就好:不停在「還差一步」,直接完成,頁面不多一頁")
    func readyHostSkips() async throws {
        let setup = FakeHerdrSetupHost(statuses: [.init(.ready)])
        let (model, _) = try await Self.savedGuide(setup)
        let before = model.pages.count

        await model.runHerdrSetup()

        #expect(model.step == .finished)
        #expect(model.pages.count == before)
        #expect(!model.pages.contains(.herdrSetup))
    }

    @Test("沒接(沒有主機服務)時存好就完成")
    func withoutModelFinishes() async throws {
        let (model, _) = try await Self.savedGuide(nil)

        await model.runHerdrSetup()

        #expect(model.step == .finished)
    }

    @Test("裝好後自動往下;主機早就存好了")
    func continuesWhenReady() async throws {
        let store = MemoryHostStore()
        let setup = FakeHerdrSetupHost(statuses: [.init(.notReady(.notInstalled, .idle)), .init(.notReady(.notInstalled, .idle)), .init(.ready)])
        let sleeper = SteppingSleeper()
        let (model, host) = try await Self.savedGuide(setup, store: store, sleeper: sleeper)

        #expect(model.step == .herdrSetup)
        #expect(!model.canGoBack)
        #expect(store.hosts.map(\.id) == [host.id], "關掉引導主機也還在")

        let running = Task { await model.runHerdrSetup() }
        try #require(await pollUntil { await sleeper.waiting == 1 })
        try await sleeper.advance()
        await running.value

        #expect(model.step == .finished)
        #expect(model.pages.contains(.herdrSetup))
        #expect(!model.suggestsAgent)
    }

    @Test("主機上一個 Agent 都沒有:完成頁建議下一步")
    func suggestsAgent() async throws {
        let setup = FakeHerdrSetupHost(statuses: [.init(.notReady(.notRunning, .idle)), .init(.notReady(.notRunning, .idle)), .init(.ready)])
        let sleeper = SteppingSleeper()
        let (model, _) = try await Self.savedGuide(setup, agents: [], sleeper: sleeper)

        let running = Task { await model.runHerdrSetup() }
        try #require(await pollUntil { await sleeper.waiting == 1 })
        try await sleeper.advance()
        await running.value

        #expect(model.suggestsAgent)
    }

    @Test("「稍後再裝」就完成引導,主機保留")
    func postpone() async throws {
        let store = MemoryHostStore()
        let setup = FakeHerdrSetupHost()
        let (model, host) = try await Self.savedGuide(setup, store: store)

        model.postponeHerdrSetup()

        #expect(model.step == .finished)
        #expect(store.hosts.map(\.id) == [host.id])
    }

    @Test("中繼配對完成:herdr 好了照舊離開引導;還沒好就留在「還差一步」")
    func relayHost() async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(HostServiceAddress("studio.tail1234.ts.net")!))
        for (report, stays) in [(HerdrSetupReport(.ready), false), (.init(.notReady(.notInstalled, .idle)), true)] {
            let model = AddHostGuideModelTests.model()
            let setup = FakeHerdrSetupHost(statuses: [report])
            model.attachHerdrSetup { _ in HerdrSetupModel(host: setup, installedAgents: { [] }, sleep: SteppingSleeper().sleep) }

            let continues = await model.adoptRelayHost(host)

            #expect(continues == stays)
            #expect((model.step == .herdrSetup) == stays)
        }
    }
}

@MainActor
@Suite("連線測試:herdr 還沒準備好")
struct HerdrNotReadyConnectionTestTests {
    @Test("HTTPS 連線測試讀到 herdr_unavailable 是通過,存得了主機", arguments: [
        HerdrUnreadiness.notInstalled, .notRunning, .undetermined,
    ])
    func httpsTestPasses(_ reason: HerdrUnreadiness) async throws {
        let connection = FakeHostConnection()
        await connection.stub(.snapshot, failure: HostServiceError.herdrUnavailable(reason))
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let model = try AddHostGuideModel(
            store: MemoryHostStore(), hostService: connections.access(tokens: InMemoryDeviceTokenStore(), http: FakeHostServiceHTTP()),
            makeChannel: ChannelFactory().make, shortcut: .importLink(AddHostGuideHTTPSTests.pairingURL))

        await model.testConnection()

        guard case .connected(let check) = model.phase else {
            Issue.record("應該通過,實際是 \(model.phase)")
            return
        }
        #expect(check.herdrVersion == nil)
        #expect(model.save() != nil)
    }
}
