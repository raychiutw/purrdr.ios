import Foundation
import PurrdrCore

/// 握手時的主機身分釘選(0.58.0、#903):連線每次撥號都在 `hello` 帶新的隨機挑戰,
/// 拿到 `welcome.host_identity` 後用 `HostIdentityCheck` 比對。
/// 沒有釘選時(首次配對)簽章正確就通過並交給 `onFirstSeen` 記下;釘選不符或簽章不對就關掉連線、丟錯誤;
/// 主機沒回報身分(舊版主機服務)維持現狀。只有 HTTPS 主機會帶它,SSH 橋接不帶。
public struct HostIdentityGuard: Sendable {
    /// 這台主機已釘選的公鑰;`nil` 是還沒有。
    public let pinned: HostIdentityPin?
    /// 第一次看到有效身分時呼叫(記下釘選);只在沒有釘選時才會呼叫。
    public let onFirstSeen: @Sendable (HostIdentityPin) -> Void

    public init(pinned: HostIdentityPin?, onFirstSeen: @escaping @Sendable (HostIdentityPin) -> Void = { _ in }) {
        self.pinned = pinned
        self.onFirstSeen = onFirstSeen
    }

    /// 每次撥號產生一個新的挑戰(32 位元組,系統亂數)。
    static func makeChallenge() -> Data {
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
    }
}
