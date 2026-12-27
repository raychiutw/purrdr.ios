import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 舊配對缺推播裝置 id(#1604):連上有回報來源的主機時補寫一次靜音清單,主機因此登記這支裝置。
@MainActor
@Suite("其他對話來源:推播登記")
struct AgentSourcePushRegistrationTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var hasSources = true
        var turnedOn = true
        var readOnly = false
        var failure = false
        let writes: Int
    }

    nonisolated private static let cases: [Case] = [
        Case(testDescription: "有來源、通知開著:寫一次", writes: 1),
        Case(testDescription: "沒有來源(只用 herdr):不送", hasSources: false, writes: 0),
        Case(testDescription: "這台沒開通知:不送", turnedOn: false, writes: 0),
        Case(testDescription: "唯讀裝置:不送", readOnly: true, writes: 0),
        Case(testDescription: "失敗靜默,開關照舊", failure: true, writes: 1),
    ]

    @Test("什麼時候補登記", arguments: cases)
    func registers(_ test: Case) async throws {
        let pluginHost = FakePushPluginHost()
        let pairings = InMemoryPushPairingStore()
        if test.turnedOn { pairings.setKeyHash("abc", forHost: "studio") }
        let service = PushSettingsModelTests.makeService(
            backend: HTTPStub(), tokens: InMemoryTokenStore(), platform: FakePushPlatform(), store: pairings)
        let connection = FakeHostConnection()
        await connection.setReadOnlyDevice(test.readOnly)
        var snapshot = HostSnapshot(version: "", agents: [], panes: [])
        if test.hasSources { snapshot.agentSources = [AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .available)] }
        await connection.stub(.snapshot, snapshot)
        var capabilities = ChannelCapabilities.make(
            channel: UnsupportedHostChannel(), connection: connection, hostName: "Studio", consent: InMemoryHostWriteConsentStore())
        capabilities.pushInstaller = .available { service in service.installer { pluginHost.installer(deviceID: $0) } }
        if test.failure { pluginHost.setUpdateMutedFailure(PushPluginError.pluginListFailed("boom")) }
        let member = HostMember(
            host: .host(UUID()), hostID: "studio", capabilities: capabilities,
            preferences: InMemoryChatPreferencesStore(), push: service)
        await member.list.updates.load()

        member.connectionEstablished()
        await member.pushRegistration?.value

        #expect(pluginHost.calls.filter { $0.hasPrefix("updateMuted") }.count == test.writes)
        #expect(member.push.problem == nil)
        #expect((member.push.state == .on) == test.turnedOn)
    }

    @Test("連著的時候主機才接上來源:當下就登記,不等下次連線;之後的快照不重複登記")
    func registersWhenSourceAppears() async throws {
        let pluginHost = FakePushPluginHost()
        let pairings = InMemoryPushPairingStore()
        pairings.setKeyHash("abc", forHost: "studio")
        let service = PushSettingsModelTests.makeService(
            backend: HTTPStub(), tokens: InMemoryTokenStore(), platform: FakePushPlatform(), store: pairings)
        let connection = FakeHostConnection()
        await connection.setReadOnlyDevice(false)
        let herdrOnly = HostSnapshot(version: "", agents: [], panes: [])
        var withSource = herdrOnly
        withSource.agentSources = [AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .available)]
        for snapshot in [herdrOnly, withSource, withSource] { await connection.stub(.snapshot, snapshot) }
        var capabilities = ChannelCapabilities.make(
            channel: UnsupportedHostChannel(), connection: connection, hostName: "Studio", consent: InMemoryHostWriteConsentStore())
        capabilities.pushInstaller = .available { service in service.installer { pluginHost.installer(deviceID: $0) } }
        let member = HostMember(
            host: .host(UUID()), hostID: "studio", capabilities: capabilities,
            preferences: InMemoryChatPreferencesStore(), push: service)
        await member.list.updates.load()
        #expect(member.pushRegistration == nil)

        for _ in ["來源出現", "沒有變"] {
            await member.list.updates.load()
            await member.pushRegistration?.value
        }

        #expect(pluginHost.calls.filter { $0.hasPrefix("updateMuted") }.count == 1)
    }
}
