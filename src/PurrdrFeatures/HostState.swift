import Foundation
import Observation
import PurrdrCore

/// 一台主機的狀態(#669):這支裝置有沒有配對、主機服務版本、關閉的更新提示、唯讀。
/// 每台主機一份,放在 `HostMember` 上(`HostsModel` 建成員時交給它);存檔重建成員時沿用同一份,
/// 刪除主機才丟掉。`HostsModel` 與畫面都只問這裡,不再各自維護以主機 id 為鍵的平行狀態。
@MainActor
@Observable
package final class HostState {
    /// 這支裝置有沒有這台主機的裝置權杖(只有 HTTPS 主機會是 `false`)。預設已配對:SSH 與 Demo 主機沒有配對這回事。
    package private(set) var isPaired = true

    package init() {}

    package func setPaired(_ paired: Bool) {
        isPaired = paired
    }
}
