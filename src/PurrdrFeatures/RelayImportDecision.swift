import Foundation
import PurrdrHTTPS

/// 從外部開啟的配對 QR code(`purrdr://pair?…`)怎麼走(#1045):
/// 帶中繼欄位且入口可用,就只走中繼配對這一條路(掃一次 → 連線中 → 等核准 → 完成),**不經 HTTPS 測試頁、不消耗配對碼**;
/// 帶中繼欄位但入口不可用(沒登入、沒綁定),說明原因與下一步,**不靜默落到 HTTPS 頁**;沒有中繼欄位維持原本的 HTTPS 配對。
public enum RelayImportDecision: Equatable, Sendable {
    case notRelay
    case pair(RelayPairingInvitation)
    case blocked(RelayPairingProblem)

    /// 這個連結帶中繼欄位嗎(不看會員狀態)。
    public static func isRelayLink(_ link: URL) -> Bool {
        RelayPairingInvitation(link: link)?.relay != nil
    }

    public static func decide(link: URL, isSignedIn: Bool, relayAvailable: Bool) -> RelayImportDecision {
        guard let invitation = RelayPairingInvitation(link: link), invitation.relay != nil else { return .notRelay }
        if relayAvailable { return .pair(invitation) }
        return .blocked(isSignedIn ? .notEnabled : .signInRequired)
    }
}
