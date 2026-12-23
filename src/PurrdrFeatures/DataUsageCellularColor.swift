import PurrdrDesign
import SwiftUI

extension Color {
    /// 流量圖的行動網路色:系統綠(使用者 2026-12-18 決定,「綠色只有 app icon 綠」的明確例外,#1416)。
    /// 語意化 token,不寫色碼;值在 `PurrdrDesign` 的表格(`data-usage-cellular`)。
    static var dataUsageCellular: Color { TransitionPalette.color("data-usage-cellular").color }
}
