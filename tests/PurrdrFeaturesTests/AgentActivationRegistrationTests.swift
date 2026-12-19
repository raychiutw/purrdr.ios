#if os(macOS)
import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 升級登記(#1488、purrdr.host#381):升級後第一次連上新版主機服務,主機還沒有這支裝置的啟用紀錄時,一次交出本機啟用清單;每台主機只做一次。
@MainActor
@Suite("升級登記:啟用 Agent")
struct AgentActivationRegistrationTests {
    final class FakeActivation: AgentActivationManaging, @unchecked Sendable {
        var status: [AgentActivation] = []
        var registered: [[AgentID]] = []
        var calls: [String] = []
        var registerFailure: (any Error)?
        func agentActivations() async throws -> [AgentActivation] { calls.append("status"); return status }
        func enableAgent(_ agent: AgentID) async throws -> [AgentActivation] { calls.append("enable"); return status }
        func disableAgent(_ agent: AgentID) async throws -> [AgentActivation] { calls.append("disable"); return status }
        func registerAgents(_ agents: [AgentID]) async throws -> [AgentActivation] {
            calls.append("register")
            if let registerFailure { throw registerFailure }
            registered.append(agents)
            return status
        }
    }

    static func entry(_ agent: AgentID, enabled: Bool) -> AgentActivation {
        AgentActivation(agent: agent, isEnabled: enabled, deviceCount: enabled ? 1 : 0, items: [])
    }

    func run(
        _ fake: FakeActivation, enabled: Set<AgentID> = [.claude, .codex], advertises: Bool? = true,
        readOnly: Bool = false, store: InMemoryAgentRegistrations = .init()
    ) async -> InMemoryAgentRegistrations {
        let registration = AgentActivationRegistration(
            hostKey: "h1", activation: fake, advertises: { advertises }, isReadOnly: { readOnly }, enabled: { enabled }, store: store)
        await registration.run()
        return store
    }

    @Test("主機沒有這支裝置的啟用紀錄:送一次本機啟用清單,並記下這台主機已登記")
    func registersWhenHostHasNoActivation() async {
        let fake = FakeActivation()
        fake.status = [Self.entry(.claude, enabled: false), Self.entry(.codex, enabled: false)]
        let store = await run(fake)
        #expect(fake.registered == [[.claude, .codex]])
        #expect(store.isRegistered(hostKey: "h1"))
    }

    @Test("同一台主機只送一次:已記下登記過,再連線不讀也不送")
    func onlyOncePerHost() async {
        let fake = FakeActivation()
        fake.status = [Self.entry(.claude, enabled: false)]
        let store = await run(fake)
        _ = await run(fake, store: store)
        #expect(fake.calls == ["status", "register"])
    }

    @Test("主機已經有啟用紀錄:不送,但記下已處理(之後使用者全關也不會被補登)")
    func skipsWhenHostAlreadyHasActivation() async {
        let fake = FakeActivation()
        fake.status = [Self.entry(.claude, enabled: true)]
        let store = await run(fake)
        #expect(fake.registered.isEmpty)
        #expect(store.isRegistered(hostKey: "h1"))
    }

    @Test("唯讀裝置不送也不記下(之後取得寫入再做)")
    func readOnlyDoesNothing() async {
        let fake = FakeActivation()
        let store = await run(fake, readOnly: true)
        #expect(fake.calls.isEmpty)
        #expect(!store.isRegistered(hostKey: "h1"))
    }

    @Test("舊主機(沒宣告能力)或不知道:不送也不記下", arguments: [false as Bool?, nil])
    func outdatedHostDoesNothing(advertises: Bool?) async {
        let fake = FakeActivation()
        let store = await run(fake, advertises: advertises)
        #expect(fake.calls.isEmpty)
        #expect(!store.isRegistered(hostKey: "h1"))
    }

    @Test("本機沒有啟用任何 Agent:不送,記下已處理")
    func emptyLocalListSendsNothing() async {
        let fake = FakeActivation()
        fake.status = [Self.entry(.claude, enabled: false)]
        let store = await run(fake, enabled: [])
        #expect(fake.registered.isEmpty)
        #expect(store.isRegistered(hostKey: "h1"))
    }

    @Test("送出失敗:不記下,下次連線再試")
    func failureIsNotRemembered() async {
        let fake = FakeActivation()
        fake.status = [Self.entry(.claude, enabled: false)]
        fake.registerFailure = HostServiceError.unexpectedResponse
        let store = await run(fake)
        #expect(!store.isRegistered(hostKey: "h1"))
    }
}
#endif
