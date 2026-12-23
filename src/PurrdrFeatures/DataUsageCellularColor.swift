import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension Color {
    /// 流量圖的行動網路色:系統綠(使用者 2026-12-18 決定,「綠色只有 app icon 綠」的明確例外,#1416)。
    /// 語意化 token,不寫色碼;`GreenUsageTests` 只放行這個檔案使用系統綠。
    static var dataUsageCellular: Color {
        #if canImport(UIKit)
        Color(uiColor: TransitionPalette.color("data-usage-cellular").system?.uiColor ?? .dataUsageCellularSystem)
        #else
        Color(nsColor: .systemGreen)
        #endif
    }
}

#if canImport(UIKit)
extension UIColor {
    /// 表格的 `SystemColor.green`(流量圖行動網路)。
    static var dataUsageCellularSystem: UIColor { .systemGreen }
}
#endif
