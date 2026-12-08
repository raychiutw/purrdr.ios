import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 一台主機的狀態(#669):這支裝置有沒有配對、主機服務版本、關閉的更新提示、唯讀。
/// 每台主機一份,放在 `HostMember` 上(`HostsModel` 建成員時交給它);存檔重建成員時沿用同一份,
/// 刪除主機才丟掉。`HostsModel` 與畫面都只問這裡,不再各自維護以主機 id 為鍵的平行狀態。
@MainActor
@Observable
package final class HostState {
    /// 這支裝置有沒有這台主機的裝置權杖(只有 HTTPS 主機會是 `false`)。預設已配對:SSH 與 Demo 主機沒有配對這回事。
    package private(set) var isPaired = true

    /// 主機回報的主機服務版本(HTTPS 主機連上後讀到;還沒讀到、SSH 與 Demo 主機是 `nil`)。
    package private(set) var hostServiceVersion: String?

    /// 使用者關閉了更新提示的版本(存在這支裝置,`HostServiceUpdates.store`;有更新的 Release 時再提示)。
    package private(set) var dismissedUpdate: String?

    /// 這支裝置是否配對成唯讀:聊天與主機總頁共用這一份,任一處偵測到唯讀兩邊都切換。
    package let readOnly = ReadOnlyDeviceTracker()

    /// 主機服務有沒有 `login_shell` 能力(HTTPS 主機連上、讀過握手後才知道;還沒讀到是 `nil`,SSH 與 Demo 主機不看這個)。
    package private(set) var hasLoginShell: Bool?

    package init() {}

    package func setHasLoginShell(_ supported: Bool?) {
        hasLoginShell = supported
    }

    package func dismissUpdate(_ offered: String?) {
        dismissedUpdate = offered
    }

    package func setHostServiceVersion(_ version: String?) {
        hostServiceVersion = version
    }

    /// 解析過的主機服務版本;看不懂的字串是 `nil`。
    package var parsedHostServiceVersion: HostServiceVersion? {
        hostServiceVersion.flatMap(HostServiceVersion.init)
    }

    /// 這台主機的主機服務夠不夠新、能用這項功能:依版本判斷功能的唯一入口(門檻只有單一最低版本
    /// `HostServiceRequirement`)。還不知道版本(還沒連上、SSH 與 Demo 主機)時先當可用,
    /// 送出時版本不足會說明要更新主機服務。
    package func supports(_ feature: HostServiceFeature) -> Bool {
        guard let installed = hostServiceVersion else { return true }
        return HostServiceRequirement.isSatisfied(by: installed)
    }

    package func setPaired(_ paired: Bool) {
        isPaired = paired
    }
}
