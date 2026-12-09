import Foundation
import PurrdrCore

/// 「主機服務太舊」說明的唯一產生處(#1150、D7)。
/// 畫面只留小提示、指向「設定 > 主機」那台主機的詳細頁;版本與更新的完整呈現只在主機詳細頁(`HostServiceSection`)。
/// 新增這類提示時在這裡加一條,不要在畫面或別的檔案各寫一句。
package enum HostServiceUpdateHint {
    /// 使用者要去的地方,所有提示用同一種寫法。
    package static var path: String { String(localized: "Settings > Hosts") }

    /// 方案用量需要較新的主機服務(主機頁用量區與聊天用量面板共用)。
    package static func planUsage(minimum: String) -> String {
        String(localized: "Plan usage needs host service \(minimum) or later. In Settings > Hosts, open this host to update it.")
    }

    /// 選資料夾需要較新的主機服務(新增聊天):先退回手動輸入。
    package static var folderBrowsing: String {
        String(localized: "To choose folders here, open this host in Settings > Hosts and update the Purrdr host service. For now, type the folder’s location.")
    }

    /// Send When Done 需要主機服務。
    package static var sendWhenDone: String {
        String(localized: "Send When Done needs a newer Purrdr host service. In Settings > Hosts, open this host to install or update it.")
    }

    // 「請在主機上執行更新指令」那一類提示(附可拷貝的指令,元件是 `HostServiceCommandRows`):
    // 全 app 同一句型「Update … Run this on the host:」,文字只在這裡(D10、#1150 補完)。

    /// 通知頁:主機服務太舊不能開通知。
    package static var notificationsCommand: String {
        String(localized: "Update the host service to turn on notifications. Run this on the host:")
    }

    /// Codex 標題設定。
    package static var codexTitleCommand: String {
        String(localized: "Update the host service to use the Codex title setting. Run this on the host:")
    }

    /// 新增聊天:接續過去的聊天。
    package static var resumeChatsCommand: String {
        String(localized: "Update the Purrdr host service to resume past chats. Run this on the host:")
    }

    /// 檔案分頁。
    package static var manageFilesCommand: String {
        String(localized: "Update the Purrdr host service to manage files. Run this on the host:")
    }

    /// Git 變更頁。
    package static var seeChangesCommand: String {
        String(localized: "Update the Purrdr host service to see changes. Run this on the host:")
    }

    /// Antigravity 的手機核准(沒有版本資訊,只說明要更新)。
    package static var antigravityApproval: String {
        String(localized: "Update the host service to use phone approval for Antigravity.")
    }

    /// 主機服務版本不足的錯誤說明(`HostErrorText` 用);知道已裝版本時一併告知。
    package static func updateRequired(installedVersion: String?) -> String {
        if let installedVersion {
            return String(localized: "This needs a newer Purrdr host service (this host has \(installedVersion)). In Settings > Hosts, open this host to update the host service.")
        }
        return String(localized: "This needs a newer Purrdr host service. In Settings > Hosts, open this host to update the host service.")
    }
}
