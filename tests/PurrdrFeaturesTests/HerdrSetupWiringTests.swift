#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 協助準備 herdr 的接線(#1580):經真正的 `HostsModel`,每台主機一份,就緒後列表立刻重讀。
@MainActor
@Suite("協助準備 herdr:接線")
struct HerdrSetupWiringTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!

    @Test("每台主機一份;就緒時叫醒列表重讀,不等退避")
    func sharedPerHostAndWakesList() async throws {
        let service = InMemoryHostService(features: ["herdr_setup", "agents_installed"]) { message in
            switch message {
            case .agentsList(let request):
                [.agentsListResult(.init(requestId: request.requestId, snapshot: HostSnapshot(version: "0.9.5", agents: [])))]
            case .herdrSetupStatus(let request):
                [.herdrSetupStatusResult(.init(requestId: request.requestId, phase: .idle, herdrState: .notRunning))]
            default:
                InMemoryHostService.rejectsUnhandled(message)
            }
        }
        service.setHerdrState(.notRunning)
        let host = HostConfiguration(name: "Studio", connection: .https(Self.address))
        let hosts = MemoryHostStore()
        hosts.hosts = [host]
        let tokens = InMemoryDeviceTokenStore()
        try tokens.setDeviceToken("token", for: host.id, connection: host.currentConnectionID)
        let model = HostsModel(
            store: hosts, demoChannel: InertHostChannel(),
            hostService: .ungated(tokens: tokens, makeConnection: { _, _ in service.connection() }),
            makeChannel: { _, _, _ in InertHostChannel() })
        model.migratesAgentSettingsOnLoad = false
        model.load()
        let member = model.member(for: .host(host.id))

        let setup = try #require(member.herdrSetupModel())
        #expect(member.herdrSetupModel() === setup)

        await setup.refresh()

        #expect(setup.status == .notReady(.notRunning, .offer(.start)))
        #expect(setup.onReady != nil)
    }

    @Test("連得上但 herdr 還沒好:主機的狀態不是離線,也不是線上")
    func overviewStatus() async throws {
        let service = InMemoryHostService { message in
            [.errorMessage(.init(requestId: message.requestID, code: .herdrUnavailable, message: "no herdr", herdrState: .notRunning))]
        }
        service.setHerdrState(.notRunning)
        let host = HostConfiguration(name: "Studio", connection: .https(Self.address))
        let store = MemoryHostStore()
        store.hosts = [host]
        let tokens = InMemoryDeviceTokenStore()
        try tokens.setDeviceToken("token", for: host.id, connection: host.currentConnectionID)
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: .ungated(tokens: tokens, makeConnection: { _, _ in service.connection() }),
            makeChannel: { _, _, _ in InertHostChannel() })
        model.migratesAgentSettingsOnLoad = false
        model.load()

        await model.member(for: .host(host.id)).list.updates.load()

        #expect(model.overview(for: .host(host.id))?.status == .herdrNotReady(.notRunning))
    }
}
#endif
