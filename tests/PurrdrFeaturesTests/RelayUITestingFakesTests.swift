import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

@testable import PurrdrFeatures

/// UI 測試用的假中繼(#1098):不連網路,配對碼決定結果(核准、被拒),規則在這裡守住,UI 測試才有確定的情境。
@Suite("中繼 UI 測試替身")
struct RelayUITestingFakesTests {
    private static let keyHash = String(repeating: "a", count: 64)
    private static let fingerprint = String(repeating: "b", count: 64)

    private func invitation(code: String) throws -> RelayPairingInvitation {
        let text = "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net%3A8443&code=\(code)"
            + "&relay_key_hash=\(Self.keyHash)&host_fingerprint=\(Self.fingerprint)"
        let url = try #require(URL(string: text))
        return try #require(RelayPairingInvitation(link: url))
    }

    private func statuses(code: String) async throws -> (statuses: [RelayPairingStatus], hostKey: Data?) {
        let box = KeyBox()
        let stream = RelayUITestingFakes.pair(
            try invitation(code: code), deviceName: "iPhone", pendingDuration: .zero
        ) { key in box.set(key) }
        var collected: [RelayPairingStatus] = []
        for try await status in stream { collected.append(status) }
        return (collected, box.value)
    }

    @Test("核准的配對碼:先待核准、再核准並交出裝置權杖與主機公鑰")
    func approved() async throws {
        let result = try await statuses(code: RelayUITestingFakes.approvedPairingCode)
        #expect(result.statuses.count == 2)
        let pending = RelayPairingStatus.pending(verificationCode: RelayUITestingFakes.verificationCode, expiresAt: "2099-01-01T00:00:00Z")
        #expect(result.statuses.first == pending)
        #expect(result.statuses.last == .approved(deviceToken: RelayUITestingFakes.deviceToken))
        #expect(result.hostKey?.count == 32)
    }

    @Test("被拒的配對碼:先待核准、再被拒")
    func denied() async throws {
        let result = try await statuses(code: RelayUITestingFakes.deniedPairingCode)
        #expect(result.statuses.count == 2)
        #expect(result.statuses.last == .denied)
    }

    @Test("其他配對碼:主機說配對碼不對")
    func wrongCode() async throws {
        let result = try await statuses(code: "ZZZZ-9999")
        #expect(result.statuses == [.failed(.invalidPairingCode, retryAfterMs: nil)])
    }

    @Test("啟用已存主機的中繼模式:回一組合法的中繼位址")
    func enrollReturnsAddress() async throws {
        let address = try await RelayUITestingFakes.enroll(name: "Studio")
        #expect(address.keyHash.count == 64)
        #expect(address.hostPublicKey.count == 64)
    }

    @Test("掃描替身的內容:帶中繼欄位,而且是核准的配對碼")
    func simulatedScanPayload() throws {
        let url = try #require(URL(string: RelayUITestingFakes.simulatedScanPayload))
        let parsed = try #require(RelayPairingInvitation(link: url))
        #expect(parsed.relay != nil)
        #expect(parsed.pairingCode == RelayUITestingFakes.approvedPairingCode)
    }

    private final class KeyBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Data?
        var value: Data? { lock.withLock { stored } }
        func set(_ data: Data) { lock.withLock { stored = data } }
    }
}
