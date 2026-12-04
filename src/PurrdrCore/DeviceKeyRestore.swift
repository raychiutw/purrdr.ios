import Foundation

/// 還原舊版 app 加進主機的公鑰,主機服務(`authorized_key.restore`)回報的結果。
public enum DeviceKeyRestoreOutcome: Equatable, Sendable {
    /// 已還原。
    case restored
    /// 使用者檔案已還原,Windows 管理員那份還沒處理(主機服務沒有管理員權限),稍後可再試。
    case restoredAdministratorsPending
    /// 沒改任何檔案,Windows 管理員那份還沒處理。
    case administratorsPending
    /// 沒有安裝紀錄:不是 app 用密碼加的。
    case notInstalledByPurrdr
    /// 有安裝紀錄,但檔案或那一行已經不在。
    case alreadyRemoved
    /// 沒改任何檔案,主機也沒說原因。
    case nothingChanged

    public init(_ result: HostServiceProtocol.AuthorizedKeyRestoreResult) {
        let pending = result.administratorsPending == true
        switch (result.restored, pending, result.reason) {
        case (true, true, _): self = .restoredAdministratorsPending
        case (true, false, _): self = .restored
        case (false, true, _): self = .administratorsPending
        case (false, false, .notInstalledByPurrdr?): self = .notInstalledByPurrdr
        case (false, false, .alreadyRemoved?): self = .alreadyRemoved
        case (false, false, _): self = .nothingChanged
        }
    }
}

/// 還原公鑰時主機服務回的錯誤(唯讀裝置與主機服務太舊沿用 `HostServiceError`)。
public enum DeviceKeyRestoreError: Error, Equatable, Sendable {
    /// 主機寫入失敗(`host_write_failed`,例如安裝紀錄壞了)。
    case hostWriteFailed(String)
    /// 公鑰空白或格式不對(`invalid_message`)。
    case invalidKey
}

/// 還原這支裝置的公鑰:一律經主機服務,太舊時照實回報,不退回 SSH。
public protocol DeviceKeyRestoring: Sendable {
    func restore(_ key: SSHPublicKey) async throws -> DeviceKeyRestoreOutcome
}
