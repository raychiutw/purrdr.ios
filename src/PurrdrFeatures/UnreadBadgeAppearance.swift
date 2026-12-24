#if canImport(UIKit)
import PurrdrDesign
import UIKit

/// 聊天 tab 的未讀數字徽章(系統 tab bar 畫的)底色改成色票 `badge`(#639):
/// 系統紅底白字只有約 3.3～3.6:1,不到 4.5:1。仍是系統的徽章,只換底色;字是系統預設的白色。
enum UnreadBadgeAppearance {
    @MainActor
    static func apply() {
        UITabBarItem.appearance().badgeColor = PaletteColor.badge.uiColor
    }
}
#endif
