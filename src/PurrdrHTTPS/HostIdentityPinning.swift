import Foundation
import PurrdrCore
import Synchronization

/// HTTPS 主機身分釘選(purrdr.ios#903)的狀態:已釘的指紋、這次連線看到的指紋、第一次看到時的通知。
///
/// 每次握手都帶隨機挑戰、驗主機的簽章,再依 `HostIdentityPolicy` 比對已釘的指紋。
/// 第一次看到身分(沒有 pin)就記下並通知 `onRemember`(由呼叫端存進主機設定);不一樣就擋下、不能略過。
public final class HostIdentityPinning: Sendable {
    private struct State {
        var pin: HostKeyFingerprint?
        var observed: HostKeyFingerprint?
        var onRemember: (@Sendable (HostKeyFingerprint) -> Void)?
    }

    private let state = Mutex(State())

    public init(pin: HostKeyFingerprint? = nil, onRemember: (@Sendable (HostKeyFingerprint) -> Void)? = nil) {
        state.withLock { $0 = State(pin: pin, observed: nil, onRemember: onRemember) }
    }

    /// 設定(或換掉)已釘的指紋與第一次看到時的通知。
    public func configure(pin: HostKeyFingerprint?, onRemember: (@Sendable (HostKeyFingerprint) -> Void)? = nil) {
        state.withLock {
            $0.pin = pin
            $0.onRemember = onRemember
        }
    }

    /// 目前已釘的指紋。
    public var pin: HostKeyFingerprint? { state.withLock { $0.pin } }
    /// 最近一次握手驗過的主機身分指紋;主機沒出示(舊版主機服務)時是 `nil`。
    public var observed: HostKeyFingerprint? { state.withLock { $0.observed } }

    /// 握手收到 welcome 後呼叫:驗簽章、比對 pin。擋下時丟錯誤;第一次看到就記下。
    func check(identity: HostServiceProtocol.HostIdentity?, challenge: String) throws {
        let presented = try identity.map { try HostIdentityVerifier.verify(identity: $0, challenge: challenge) }
        // 判斷與寫入 pin 在同一個鎖內,並行握手不會都得到 .remember 而接受不同身分。
        let (decision, notify): (HostIdentityPolicy.Decision, (@Sendable (HostKeyFingerprint) -> Void)?) = state.withLock {
            $0.observed = presented
            let decision = HostIdentityPolicy.evaluate(presented: presented, pinned: $0.pin)
            if case .remember(let fingerprint) = decision { $0.pin = fingerprint }
            return (decision, $0.onRemember)
        }
        switch decision {
        case .accept: break
        case .reject(let error): throw error
        case .remember(let fingerprint): notify?(fingerprint)
        }
    }
}
