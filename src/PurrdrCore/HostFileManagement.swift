import Foundation

/// 主機檔案管理(spec #1131、#1134)的能力判斷:主機服務有沒有宣告能做完整檔案管理。
/// 看 `welcome.features`(旗標名稱只寫在 `HostServiceFeature.fileManagement.capabilityName` 一處),
/// SSH 橋接、HTTPS、中繼三種連線一致,不看有沒有 SSH,也不提高全域最低版本。
public protocol FileManagementCapabilityReading: Sendable {
    /// 讀主機服務的能力。連不上時丟錯(呼叫端當成離線),不當成舊主機。
    func fileManagementCapability() async throws -> FileManagementCapability
}

public enum FileManagementCapability: Equatable, Sendable {
    /// 主機服務宣告了主機檔案管理。
    case available
    /// 主機服務沒宣告:要更新主機服務(帶已安裝的版本,更新指令依它決定;不知道時 `nil`)。
    case needsNewerHostService(installedVersion: String?)
}
