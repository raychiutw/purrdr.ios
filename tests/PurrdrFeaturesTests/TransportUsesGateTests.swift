import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 中繼傳輸取憑證前一定問撥號閘門(#1383):閘門擋住期間不回憑證,放行後才回。
@MainActor
@Suite("中繼傳輸使用撥號閘門")
struct TransportUsesGateTests {
    let host = UUID()
    let address = RelayAddress(keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!

    @Test("取憑證前先 permit:租約持有期間等待,釋放後才回憑證")
    func credentialWaitsForTheGate() async throws {
        let slot = ConnectionSlot(host: host, connection: ConnectionID(UUID()))
        let appKeys = InMemoryRelayAppKeyStore()
        try appKeys.setAppKey("key-1", for: host)
        let executor = ManualRetirementExecutor()
        let credentials = ConnectionCredentials(
            store: InMemoryDeviceTokenStore(), adapters: .recording(appKeys: appKeys) { _ in .attempt({ _ in }) }, executor: executor)
        credentials.retire(
            .discarded(token: "old", slot: slot, via: .relay(address), attachments: .none, isPendingApproval: false, reason: .repaired))
        let provider = StoredRelayCredentials(
            hostID: host, address: address, appKeys: appKeys, gate: credentials.gate, ref: ConnectionRef(slot: slot, method: .relay))

        let pending = Task { try await provider.credential() }
        await credentials.waitUntilDialWaiting(1)
        executor.succeed(0)

        let credential = try await pending.value
        #expect(credential.appKey == "key-1")
    }

    @Test("沒有閘門(撤銷用的連線)時直接取憑證,不等任何租約")
    func revocationConnectionsAreNotGated() async throws {
        let appKeys = InMemoryRelayAppKeyStore()
        try appKeys.setAppKey("key-1", for: host)
        let provider = StoredRelayCredentials(
            hostID: host, address: address, appKeys: appKeys, gate: nil,
            ref: ConnectionRef(slot: ConnectionSlot(host: host, connection: ConnectionID(UUID())), method: .relay))
        #expect(try await provider.credential().appKey == "key-1")
    }
}
