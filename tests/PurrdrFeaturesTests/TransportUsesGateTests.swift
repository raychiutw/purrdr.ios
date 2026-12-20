import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// 三種傳輸(HTTPS、SSH 橋接、中繼)取憑證前都一定問撥號閘門(#1383、ADR-0036)。閘門的等待與放行規則在 `ConnectionCredentialsTests`,
/// 這裡只守「每種傳輸真的有呼叫它」:走各自正式的組裝路徑(`HostServiceAccess`、`SSHHostAdapter`、`RelayRuntime.connectionFactory`),
/// 用記錄式的假閘門計次並讓它丟錯(撥號就停在閘門,不連網路);拿掉任一種傳輸的 `permit` 呼叫,對應的測試是紅燈,不是卡住。
@MainActor
@Suite("三種傳輸都使用撥號閘門")
struct TransportUsesGateTests {
    final class RecordingGate: DialGating, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [ConnectionRef] = []
        var refs: [ConnectionRef] { lock.withLock { recorded } }
        func permit(_ ref: ConnectionRef) async throws {
            lock.withLock { recorded.append(ref) }
            throw CancellationError()
        }
    }

    let httpsHost = HostConfiguration(name: "Box", hostService: HostServiceAddress(host: "box.tail1234.ts.net", port: 443)!)
    let sshHost = HostConfiguration(name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"), operatingSystem: .macOS)
    let address = RelayAddress(
        keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!

    func ref(_ host: HostConfiguration, _ method: HostConfiguration.ConnectionMethod) -> ConnectionRef {
        ConnectionRef(slot: ConnectionSlot(host: host.id, connection: host.currentConnectionID), method: method)
    }

    @Test("HTTPS:撥號取權杖前問閘門,帶的是這一組的 ref")
    func httpsAsksTheGate() async throws {
        let gate = RecordingGate()
        let access = HostServiceAccess(tokens: InMemoryDeviceTokenStore(), gate: gate)
        let connection = access.connection(for: ConnectionSlot(host: httpsHost.id, connection: httpsHost.currentConnectionID), address: httpsHost.hostService!)

        _ = try? await connection.readSnapshot()

        #expect(gate.refs == [ref(httpsHost, .https)])
    }

    @Test("SSH 橋接:取權杖(含 ssh-pair 換權杖)前問閘門")
    func sshBridgeAsksTheGate() async throws {
        let gate = RecordingGate()
        let access = HostServiceAccess(tokens: InMemoryDeviceTokenStore(), gate: gate)
        let adapter = SSHHostAdapter(environment: HostAdapterEnvironment(
            makeChannel: { _, _, _ in InertHostChannel() }, credentials: HostCredentials(), hostService: access, pushService: nil,
            traffic: HostTrafficWiring(meter: { nil }), diagnostics: .system(category: "test"),
            recordOperatingSystem: { _, _ in }, consent: InMemoryHostWriteConsentStore(),
            leftoverClearers: HostLeftoverClearers.production))
        let connection = try #require(adapter.capabilities(for: sshHost).hostServiceConnection.value)

        _ = try? await connection.readSnapshot()

        #expect(gate.refs == [ref(sshHost, sshHost.connection.method)])
    }

    @Test("中繼:取憑證(app 金鑰)前問閘門,只問一次")
    func relayAsksTheGate() async throws {
        let gate = RecordingGate()
        let appKeys = InMemoryRelayAppKeyStore()
        let runtime = RelayRuntime(appKeys: appKeys)
        let host = HostConfiguration(name: "Relay", connection: .relay(address))
        // 有裝置權杖才會真的撥號(沒有權杖時連線在撥號前就以「還沒配對」結束)。
        let tokens = InMemoryDeviceTokenStore()
        try tokens.setDeviceToken("device-token", for: host.id, connection: host.currentConnectionID)
        let access = HostServiceAccess(
            tokens: tokens, makeRelayConnection: runtime.connectionFactory(appVersion: nil), relayRuntime: runtime, gate: gate)
        let connection = access.connection(for: ConnectionSlot(host: host.id, connection: host.currentConnectionID), relay: address)

        _ = try? await connection.readSnapshot()

        #expect(gate.refs == [ref(host, .relay)])
    }
}
