import Foundation
import PurrdrCore
import PurrdrHTTPS

/// UI 測試的假中繼(#1098,旗標 `-uiTestingRelayMode`):不連網路,讓中繼配對與啟用的畫面走得完。
///
/// 配對碼決定結果(模擬主機端的回應):`K7QM-2XPA` 先待核准、再核准;`DENY-0001` 先待核准、再被拒;其他配對碼是主機說配對碼不對。
/// 只有 `HostServiceAccess.uiTesting(relayFakes: true)` 會用到,正式 app 不會碰這個型別。
public enum RelayUITestingFakes {
    /// 核准的情境(與 `-uiTestingPairingScan` 的 HTTPS 配對碼相同)。
    static let approvedPairingCode = "K7QM-2XPA"
    /// 待核准之後被拒絕的情境。
    static let deniedPairingCode = "DENY-0001"
    /// 待核准時顯示的驗證碼。
    static let verificationCode = "482913"
    /// 核准後交給 app 的裝置權杖(只在記憶體)。
    static let deviceToken = "ui-testing-relay-device-token"

    private static let keyHash = String(repeating: "a", count: 64)
    private static let fingerprint = String(repeating: "b", count: 64)
    /// 假主機的 Noise 公鑰(32 bytes);它的 hex 是核准後存下的中繼位址的一部分。
    private static let hostPublicKey = Data(repeating: 0x42, count: 32)

    /// `-uiTestingPairingScan` 搭配 `-uiTestingRelayMode` 時,掃描替身「掃到」的中繼配對 QR code。
    public static let simulatedScanPayload =
        "purrdr://pair?address=https%3A%2F%2Frelay-mac.tail1234.ts.net%3A8443&code=\(approvedPairingCode)"
        + "&relay_key_hash=\(keyHash)&host_fingerprint=\(fingerprint)"

    /// 假的 `RelayPairingModel.Pair`:交出主機公鑰,依配對碼回狀態。`pendingDuration` 是待核准停留的時間(測試用 `.zero`)。
    static func pair(
        _ invitation: RelayPairingInvitation, deviceName: String, pendingDuration: Duration = .seconds(5),
        onHostPublicKey: @escaping @Sendable (Data) -> Void
    ) -> AsyncThrowingStream<RelayPairingStatus, any Error> {
        let (stream, continuation) = AsyncThrowingStream<RelayPairingStatus, any Error>.makeStream()
        let code = invitation.pairingCode.uppercased()
        let task = Task {
            if code != approvedPairingCode, code != deniedPairingCode {
                continuation.yield(.failed(.invalidPairingCode, retryAfterMs: nil))
                continuation.finish()
                return
            }
            onHostPublicKey(hostPublicKey)
            continuation.yield(.pending(verificationCode: verificationCode, expiresAt: "2099-01-01T00:00:00Z"))
            if pendingDuration > .zero {
                do { try await Task.sleep(for: pendingDuration) } catch {
                    continuation.finish()
                    return
                }
            }
            continuation.yield(code == approvedPairingCode ? .approved(deviceToken: deviceToken) : .denied)
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// 假的啟用:不碰主機與後台,回一組合法的中繼位址。
    static func enroll(name: String) async throws -> RelayAddress {
        guard let address = RelayAddress(keyHash: String(repeating: "c", count: 64), hostPublicKey: hex(hostPublicKey)) else {
            throw RelayEndpointError.notProvisioned
        }
        return address
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}
