import Foundation

/// 「中繼模式」這個連線方式要不要出現在編輯器的選項(#979):新增主機一律可選(沒有中繼服務時引導部署,purrdr.host#329);
/// 已存主機改用中繼(`relayAvailable`)另有條件。已存的中繼主機不受影響(畫面仍照主機的連線方式顯示)。
public enum RelayModeAvailability {
    /// 新增與編輯主機可選的連線方式(依畫面順序):中繼模式只在 `relayAvailable` 時加在最後。
    public static func selectableMethods(relayAvailable: Bool) -> [HostConfiguration.ConnectionMethod] {
        [.tailscaleSSH, .openSSH, .https] + (relayAvailable ? [.relay] : [])
    }
}
