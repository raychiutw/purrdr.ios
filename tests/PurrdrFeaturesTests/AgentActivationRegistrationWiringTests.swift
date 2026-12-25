#if os(macOS)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 升級登記的接線(#1488):經真正的 `HostsModel`(主機更新來源讀到快照 → `onConnected` → `registerActivations`),
/// 連上後送出一次 `agent_activation.register`,之後重新連線不再送。
@MainActor
@Suite("升級登記:連線建立後的接線")
struct AgentActivationRegistrationWiringTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!

    static func service() -> InMemoryHostService {
        InMemoryHostService(features: ["agent_activation"]) { message in
            switch message {
            case .agentsList(let request):
                [.agentsListResult(.init(requestId: request.requestId, snapshot: HostSnapshot(version: "0.9.5", agents: [])))]
            case .agentActivationStatus(let request):
                [.agentActivationStatusResult(.init(requestId: request.requestId, agents: []))]
            case .agentActivationRegister(let request):
                [.agentActivationRegisterResult(.init(requestId: request.requestId, agents: []))]
            default:
                InMemoryHostService.rejectsUnhandled(message)
            }
        }
    }

    private func makeMember(service: InMemoryHostService, store: InMemoryAgentRegistrations) -> (HostsModel, HostMember) {
        var host = HostConfiguration(name: "Studio", connection: .https(Self.address))
        host.enabledAgents = [.claude, .codex]
        let hosts = MemoryHostStore()
        hosts.hosts = [host]
        let tokens = InMemoryDeviceTokenStore()
        try? tokens.setDeviceToken("token", for: host.id, connection: host.currentConnectionID)
        let model = HostsModel(
            store: hosts, demoChannel: InertHostChannel(),
            hostService: .ungated(tokens: tokens, makeConnection: { _, _ in service.connection() }),
            agentRegistrations: store, makeChannel: { _, _, _ in InertHostChannel() })
        model.migratesAgentSettingsOnLoad = false
        model.load()
        return (model, model.member(for: .host(host.id)))
    }

    private func connect(_ member: HostMember) async throws {
        await member.list.updates.load()
        // 連線建立的通知與登記都在背景:等登記啟動(或確定不會啟動)再等它做完。
        try await waitUntil { member.activationRegistration != nil }
        await member.activationRegistration?.value
    }

    @Test("連上後送出一次登記(本機啟用清單),重新連線不再送")
    func registersOnceAcrossReconnects() async throws {
        let service = Self.service()
        let store = InMemoryAgentRegistrations()
        let (model, member) = makeMember(service: service, store: store)
        defer { withExtendedLifetime(model) {} }

        try await connect(member)
        let registers = service.requests(of: "agent_activation.register")
        #expect(registers.count == 1)
        if case .agentActivationRegister(let request) = registers.first { #expect(request.agents == ["claude", "codex"]) }

        service.fail("agents.list", code: .herdrUnavailable)
        await member.list.updates.load()
        try await connect(member)

        #expect(service.requests(of: "agent_activation.register").count == 1)
        #expect(service.requests(of: "agent_activation.status").count == 1)
    }
}
#endif
