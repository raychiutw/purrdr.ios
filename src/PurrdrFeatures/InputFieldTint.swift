import SwiftUI
#if canImport(UIKit)
import UIKit

/// 搜尋欄(`.searchable`)由系統的 `UISearchTextField` 畫:SwiftUI 的 tint 只能設在整個內容上(會連帶改到其他控制項),
/// 所以只對搜尋輸入框以外觀代理設成選取色(#1366)。app 啟動時呼叫一次。
///
/// 副作用與限制(0.54 review 查證):
/// - 外觀代理是整個 process 的 `UISearchTextField`,包括之後新增的搜尋欄與系統元件在 app 內用到的;目前只有 `TopBarViews`、
///   `FolderBrowserView` 兩處 `.searchable`,符合需求,新增搜尋欄預期也要是選取色,所以不縮小範圍。
/// - 外觀代理只在視圖加進視窗時套用「沒被明確設定過」的屬性;`.searchable` 由 UISearchController 的搜尋列承載,
///   原始碼與文件都看不出 SwiftUI 會對搜尋輸入框明確設 `tintColor`(app 主色是從上層「繼承」,不算明確設定),所以預期外觀代理生效。
///   **需實機確認**:游標、選取反白與輸入法膠囊在搜尋欄真的是選取色(單元測試只能比對原始碼,看不到 UIKit 實際行為)。
extension UIColor {
    /// 輸入元件的 tint(游標、選取反白與把手、輸入法膠囊,#1366):App 主色綠,淺色 #0B7A5C、深色 #15805F
    /// (深色不用亮綠:白字膠囊對比 4.9、對深色底 3.5)。
    static var selectionTint: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0x15 / 255, green: 0x80 / 255, blue: 0x5F / 255, alpha: 1)
                : UIColor(red: 0x0B / 255, green: 0x7A / 255, blue: 0x5C / 255, alpha: 1)
        }
    }
}

@MainActor public enum InputFieldAppearance {
    public static func install() {
        UISearchTextField.appearance().tintColor = UIColor.selectionTint
    }
}
#endif

extension View {
    /// 文字輸入元件的 tint 是選取色(App 主色綠,#1366):鍵盤輸入法提示膠囊、游標與選取反白與把手都跟著。
    func inputFieldTint() -> some View {
        #if canImport(UIKit)
        tint(Color(UIColor.selectionTint))
        #else
        tint(.primary)
        #endif
    }
}
