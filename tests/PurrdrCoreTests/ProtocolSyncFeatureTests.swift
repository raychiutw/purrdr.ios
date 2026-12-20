import Foundation
import PurrdrCore
@testable import PurrdrDemo
@testable import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 協定同步到主機 538c540(#867):新功能旗標、新訊息的路由、Demo 與測試替身的基本回應。
@Suite("協定同步:slash 脈絡與公鑰還原")
struct ProtocolSyncFeatureTests {
    @Test("功能旗標:slash_list_context、authorized_key_restore 可用於要求更新主機服務")
    func featuresExist() {
        #expect(HostServiceFeature.slashListContext.rawValue == "slashListContext")
        #expect(HostServiceFeature.authorizedKeyRestore.rawValue == "authorizedKeyRestore")
        #expect(HostServiceFeature.allCases.contains(.slashListContext))
        #expect(HostServiceFeature.allCases.contains(.authorizedKeyRestore))
    }

    @Test("authorized_key.restore.result 的 requestID 是它的 request_id", arguments: [
        ("server.authorized-key-restore-result.json", "r-ak-1"),
        ("server.authorized-key-restore-result-skipped.json", "r-ak-2"),
        ("server.authorized-key-restore-result-administrators-pending.json", "r-ak-3"),
    ])
    func restoreResultCarriesRequestID(example: String, expectedRequestID: String) throws {
        let message = try AgentRequestRoutingTests.server(example)

        #expect(message.requestID == expectedRequestID)
        #expect(message.streamID == nil)
    }

    @Test("連線把 authorized_key.restore 交給主機並收回對應的 result")
    func restoreRoundTripsThroughSession() async throws {
        let service = InMemoryHostService { message in
            guard case .authorizedKeyRestore(let request) = message else { return [] }
            return [.authorizedKeyRestoreResult(.init(requestId: request.requestId, restored: true))]
        }
        let connection = HTTPSHostConnection(transport: service, deviceToken: { "t" })

        let reply = try await connection.send { .authorizedKeyRestore(.init(requestId: $0, publicKey: "ssh-ed25519 AAAA k")) }

        guard case .authorizedKeyRestoreResult(let result) = reply else {
            Issue.record("不是 authorized_key.restore.result:\(reply)")
            return
        }
        #expect(result.restored)
    }

    @Test("Demo 主機:握手宣告兩個新功能")
    func demoAdvertisesFeatures() async throws {
        let connection = HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(sleep: { _ in })), deviceToken: { "demo-device-token" })

        let welcome = try await connection.hostServiceInfo()

        #expect(welcome.features?.contains("slash_list_context") == true)
        #expect(welcome.features?.contains("authorized_key_restore") == true)
    }

    @Test("Demo 主機:authorized_key.restore 回已還原")
    func demoRestoresKey() async throws {
        let connection = HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(sleep: { _ in })), deviceToken: { "demo-device-token" })

        let reply = try await connection.send { .authorizedKeyRestore(.init(requestId: $0, publicKey: "ssh-ed25519 AAAA k")) }

        guard case .authorizedKeyRestoreResult(let result) = reply else {
            Issue.record("不是 authorized_key.restore.result:\(reply)")
            return
        }
        #expect(result.restored)
        #expect(result.reason == nil)
    }

    @Test("Demo 主機:帶 pane_id 的 slash.list 照樣回清單")
    func demoSlashListWithPaneID() async throws {
        let connection = HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(sleep: { _ in })), deviceToken: { "demo-device-token" })

        let reply = try await connection.send { .slashList(.init(requestId: $0, paneId: "w1:p1")) }

        guard case .slashListResult(let result) = reply else {
            Issue.record("不是 slash.list.result:\(reply)")
            return
        }
        #expect(!result.commands.isEmpty)
    }
}

@Suite("slash_list_agents 功能旗標")
struct SlashListAgentsFeatureTests {
    @Test("能力名稱是 slash_list_agents")
    func capabilityName() {
        #expect(HostServiceFeature.slashListAgents.capabilityName == "slash_list_agents")
    }
}
