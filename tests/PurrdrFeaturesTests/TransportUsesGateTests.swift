import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 中繼傳輸取憑證前一定問撥號閘門(#1383)。閘門的等待與放行規則在 `ConnectionCredentialsTests`,這裡只守「傳輸有呼叫它」:
/// 用記錄式的假閘門,所以拿掉 `permit` 呼叫時是紅燈(不是卡住)。
@MainActor
@Suite("中繼傳輸使用撥號閘門")
struct TransportUsesGateTests {
    let host = UUID()
    let address = RelayAddress(keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!

    final class RecordingGate: DialGating, @unchecked Sendable {
        var refs: [ConnectionRef] = []
        var error: (any Error)?
        func permit(_ ref: ConnectionRef) async throws {
            refs.append(ref)
            if let error { throw error }
        }
    }

    func provider(gate: (any DialGating)?, appKey: String? = "key-1") throws -> (StoredRelayCredentials, ConnectionRef) {
        let appKeys = InMemoryRelayAppKeyStore()
        if let appKey { try appKeys.setAppKey(appKey, for: host) }
        let ref = ConnectionRef(slot: ConnectionSlot(host: host, connection: ConnectionID(UUID())), method: .relay)
        return (StoredRelayCredentials(hostID: host, address: address, appKeys: appKeys, gate: gate, ref: ref), ref)
    }

    @Test("取憑證前問閘門,帶的是這條連線的 ref")
    func credentialAsksTheGateFirst() async throws {
        let gate = RecordingGate()
        let (provider, ref) = try provider(gate: gate)

        let credential = try await provider.credential()

        #expect(gate.refs == [ref])
        #expect(credential.appKey == "key-1")
    }

    @Test("閘門不放行(丟錯)就沒有憑證:不會繞過閘門直接撥號")
    func gateFailureStopsTheDial() async throws {
        let gate = RecordingGate()
        gate.error = CancellationError()
        let (provider, _) = try provider(gate: gate)

        await #expect(throws: CancellationError.self) { try await provider.credential() }
    }

    @Test("沒有閘門(撤銷用的連線)時直接取憑證,不等任何租約")
    func revocationConnectionsAreNotGated() async throws {
        let (provider, _) = try provider(gate: nil)
        #expect(try await provider.credential().appKey == "key-1")
    }
}
