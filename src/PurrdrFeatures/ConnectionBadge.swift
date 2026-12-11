import Foundation
import PurrdrCore

/// 主機清單列的「目前連線方式」標示(#1270、ADR-0033、GLOSSARY「備援中」):SF Symbol 圖示加簡短白話文字加 VoiceOver 完整句子,
/// 不只靠顏色。純值:規則集中在這裡,畫面只負責畫。
///
/// 「備援中」與「已改用 X」是兩件事:前者是前面的連線方式連不上才改用後面那組,後者是使用者自己指定非第一組。
/// 兩者由 `Marker` 從備援引擎的狀態(`HostFailoverStatus.isFailedOver`／`isManualChoice`)注入;沒有備援引擎時恆為 `nil`。
package struct ConnectionBadge: Equatable, Sendable {
    /// 備援引擎給的附註。
    package enum Marker: Equatable, Sendable {
        /// 備援中:前面的連線方式連不上,改用後面那組。
        case failedOver
        /// 已改用 X:使用者自己指定了非第一組。
        case switched
    }

    /// SF Symbols 名稱。
    package let symbol: String
    /// 畫面上的簡短文字。
    package let text: String
    /// VoiceOver 念的完整句子。
    package let voiceOver: String

    /// 範例主機與還沒能連線的狀態(未配對、待重新確認、herdr 太舊)沒有標示。
    /// - Parameters:
    ///   - triedCount: 連不上時已試過幾種連線方式(備援引擎提供);`nil` 或 1 不顯示次數。
    package init?(method: HostConfiguration.ConnectionMethod?, status: HostOverview.Status, marker: Marker? = nil, triedCount: Int? = nil) {
        guard let method else { return nil }
        let name: String
        let icon: String
        switch method {
        case .tailscaleSSH: (name, icon) = (String(localized: "Tailscale (SSH)"), "network")
        case .https: (name, icon) = (String(localized: "Tailscale (Secure Connection)"), "lock")
        case .openSSH: (name, icon) = (String(localized: "SSH"), "terminal")
        case .relay: (name, icon) = (String(localized: "Relay Mode"), "point.3.connected.trianglepath.dotted")
        }
        switch status {
        case .demo, .needsPairing, .needsReconfirmation, .herdrTooOld:
            return nil
        case .offline:
            // 狀態列已經寫「連不上這台主機」:這一行只補狀態列沒有的資訊(已試幾種、是哪個方式)。
            symbol = "exclamationmark.triangle"
            if let triedCount, triedCount > 1 {
                text = String(localized: "Tried \(triedCount) connection methods")
                voiceOver = text
            } else {
                text = name
                voiceOver = String(localized: "Couldn’t connect through \(name)")
            }
        case .connecting:
            // 狀態列已經寫「連線中」:這一行只補是哪個方式。
            symbol = icon
            text = name
            voiceOver = String(localized: "Through \(name)")
        case .online, .readOnly:
            switch marker {
            case .failedOver:
                symbol = "arrow.triangle.2.circlepath"
                text = String(localized: "Backup in Use · \(name)")
                voiceOver = String(localized: "Using a backup connection through \(name)")
            case .switched:
                symbol = "arrow.triangle.swap"
                text = String(localized: "Switched to \(name)")
                voiceOver = String(localized: "Switched to \(name)")
            case nil:
                symbol = icon
                if method == .relay {
                    text = String(localized: "Relay Mode · Uses Quota")
                    voiceOver = String(localized: "Connected through Relay Mode, uses your relay quota")
                } else {
                    text = name
                    voiceOver = String(localized: "Connected through \(name)")
                }
            }
        }
    }
}
