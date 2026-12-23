import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrNotificationContent
import PurrdrTestSupport
import Testing

@MainActor
@Suite("這支裝置的授權名稱")
struct AppDeviceNameTests {
    @Test("型號加 app 名稱;認不得的硬體代號依裝置種類退回通用名稱", arguments: [
        ("iPhone18,3", .phone, "com.raychiu.purrdr", "iPhone 17 · Purrdr"),
        ("iPhone18,3", .phone, "com.raychiu.purrdr.beta", "iPhone 17 · Purrdr Beta"),
        ("iPhone18,4", .phone, "com.raychiu.purrdr", "iPhone Air · Purrdr"),
        ("iPad16,3", .pad, "com.raychiu.purrdr", "iPad Pro 11-inch (M4) · Purrdr"),
        ("iPhone99,1", .phone, "com.raychiu.purrdr", "iPhone · Purrdr"),
        ("iPad99,1", .pad, "com.raychiu.purrdr.beta", "iPad · Purrdr Beta"),
        ("arm64", .pad, "com.raychiu.purrdr", "iPad · Purrdr"),
        ("", .pad, "com.raychiu.purrdr", "iPad · Purrdr"),
        ("", .phone, "com.raychiu.purrdr", "iPhone · Purrdr"),
    ] as [(String, AppDeviceName.Kind, String, String)])
    func modelAndAppName(hardware: String, kind: AppDeviceName.Kind, bundleID: String, expected: String) {
        #expect(AppDeviceName.text(hardwareIdentifier: hardware, kind: kind, identity: AppIdentity(bundleID: bundleID)) == expected)
    }

    @Test("每個型號的名稱都在主機的長度上限(64 字)內,不會被截掉 app 名稱")
    func namesFitHostLimit() {
        let beta = AppIdentity(bundleID: AppIdentity.betaBundleID)
        #expect(AppDeviceName.models.count > 80)
        for hardware in AppDeviceName.models.keys {
            #expect(AppDeviceName.text(hardwareIdentifier: hardware, kind: .phone, identity: beta).count <= 64, "\(hardware)")
        }
    }

    @Test("HTTPS、SSH 橋接、中繼的握手都帶同一個裝置名稱")
    func everyTransportCarriesDeviceName() async throws {
        let relay = RelayRuntime(appKeys: InMemoryRelayAppKeyStore())
        let access = HostServiceAccess.system(deviceName: "iPhone 17 · Purrdr", appVersion: "7.7.7", relay: relay)
        let host = HostAdaptersTests.httpsHost
        let ref = ConnectionRef(slot: ConnectionSlot(host: host.id, connection: host.currentConnectionID), method: .https)
        let source = DeviceTokenSource.fixed("token-ok", ref: ref)

        let https = access.makeConnection(try #require(host.hostService), source) as? HTTPSHostConnection
        let address = try #require(RelayAddress(
            keyHash: String(repeating: "a", count: 64), hostPublicKey: String(repeating: "b", count: 64), relayURL: "https://relay.example.workers.dev"))
        let relayed = access.makeRelayConnection?(address, source) as? HTTPSHostConnection
        let adapter = SSHHostAdapter(environment: HostAdapterEnvironment(
            makeChannel: { _, _, _ in InertHostChannel() }, credentials: HostCredentials(), hostService: access, pushService: nil,
            traffic: HostTrafficWiring(meter: { nil }), diagnostics: .system(category: "test"),
            recordOperatingSystem: { _, _ in }, consent: InMemoryHostWriteConsentStore(),
            leftoverClearers: HostLeftoverClearers.production))
        let bridged = adapter.capabilities(for: HostAdaptersTests.sshHost).hostServiceConnection.value

        #expect(await https?.handshakeDeviceName == "iPhone 17 · Purrdr")
        #expect(await relayed?.handshakeDeviceName == "iPhone 17 · Purrdr")
        #expect(await bridged?.handshakeDeviceName == "iPhone 17 · Purrdr")
    }
}
