import Foundation
import PurrdrHTTPS

/// 從外部開啟的配對 QR code(`purrdr://pair?…`)怎麼走(#1045、purrdr.host#ADR-0032):
/// 帶中繼欄位就只走中繼配對這一條路(掃一次 → 連線中 → 等核准 → 完成),**不經 HTTPS 測試頁、不消耗配對碼**,
/// 不需要登入或 Cloudflare 權杖;沒有中繼欄位維持原本的 HTTPS 配對。
public enum RelayImportDecision: Equatable, Sendable {
    case notRelay
    case pair(RelayPairingInvitation)

    /// 這個連結帶中繼欄位嗎。
    public static func isRelayLink(_ link: URL) -> Bool {
        RelayPairingInvitation(link: link)?.relay != nil
    }

    public static func decide(link: URL) -> RelayImportDecision {
        guard let invitation = RelayPairingInvitation(link: link), invitation.relay != nil else { return .notRelay }
        return .pair(invitation)
    }
}
