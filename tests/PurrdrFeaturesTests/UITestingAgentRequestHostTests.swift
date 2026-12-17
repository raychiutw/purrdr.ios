import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// UI 測試替身要把結構化的 Agent 請求(核准卡、提問卡)接到 HTTPS 主機;唯讀權杖照主機服務規則回報唯讀,不是沒有卡。
@MainActor
@Suite("UI 測試替身:Agent 請求")
struct UITestingAgentRequestHostTests {
    private func host(token: String, hostServiceVersion: String = FixedHostServiceReleases.uiTestingLatestVersion) throws -> (any AgentRequestHosting)? {
        let id = UUID()
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net"))
        let access = HostServiceAccess.uiTesting(base: InMemoryHostService().connection(), hostServiceVersion: hostServiceVersion)
        let slot = ConnectionSlot(host: id, connection: HostConfiguration(id: id, name: "Studio", hostService: address).currentConnectionID)
        try access.tokens.setDeviceToken(token, for: slot.host, connection: slot.connection)
        let connection = access.connection(for: slot, address: address)
        return (connection as? any AgentRequestHostProviding)?.agentRequestHost
    }

    @Test("唯讀權杖:仍有請求來源,回報唯讀、回答被拒")
    func readOnlyTokenStillHasRequestHost() async throws {
        let requestHost = try #require(try host(token: "ui-testing-read-only-token"), "唯讀權杖沒有 Agent 請求來源,畫面就不會有核准卡")
        #expect(try await requestHost.isReadOnlyDevice())
        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await requestHost.answerPermission(agentRequestID: "r", choice: .allowOnce)
        }
    }

    @Test("連線先組出、權杖之後才寫入:唯讀仍照權杖回報")
    func tokenWrittenAfterTheConnectionIsBuilt() async throws {
        let id = UUID()
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net"))
        let access = HostServiceAccess.uiTesting(base: InMemoryHostService().connection())
        let connectionID = HostConfiguration(id: id, name: "Studio", hostService: address).currentConnectionID
        let connection = access.connection(for: ConnectionSlot(host: id, connection: connectionID), address: address)
        let requestHost = try #require((connection as? any AgentRequestHostProviding)?.agentRequestHost, "權杖還沒寫入時也要有請求來源")
        try access.tokens.setDeviceToken("ui-testing-read-only-token", for: id, connection: connectionID)
        #expect(try await requestHost.isReadOnlyDevice())
    }

    @Test("主機回報舊版(-demoOutdatedHostService):請求來源照樣有,唯讀仍回報唯讀")
    func outdatedReportedVersionStillHasRequestHost() async throws {
        let requestHost = try #require(
            try host(token: "ui-testing-read-only-token", hostServiceVersion: "0.0.1"), "舊版主機服務的唯讀裝置也要看得到核准卡")
        #expect(try await requestHost.isReadOnlyDevice())
    }

    @Test("一般權杖:有請求來源、非唯讀")
    func normalTokenHasRequestHost() async throws {
        let requestHost = try #require(try host(token: "ui-testing-token"))
        #expect(try await requestHost.isReadOnlyDevice() == false)
    }

    @Test("唯讀權杖的已存 HTTPS 主機:聊天拿得到 Agent 請求 model")
    func memberOfReadOnlyHostHasAgentRequests() throws {
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net"))
        let configuration = HostConfiguration(id: UUID(), name: "Studio", hostService: address)
        let access = HostServiceAccess.uiTesting(base: InMemoryHostService().connection())
        try access.tokens.setDeviceToken(
            "ui-testing-read-only-token", for: configuration.id, connection: configuration.currentConnectionID)
        let store = MemoryHostStore()
        store.hosts = [configuration]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: access, makeChannel: ChannelFactory().make)
        model.load()
        let member = model.member(for: .host(configuration.id))
        #expect(member.agentRequests != nil, "唯讀權杖的 HTTPS 主機沒有 Agent 請求 model")
    }
}
