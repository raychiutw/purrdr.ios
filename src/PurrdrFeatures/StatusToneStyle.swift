import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI

extension StatusTone {
    /// 對照表的色票角色;只給符號與圓點用。
    var paletteColor: PaletteColor {
        switch self {
        case .attention: .statusNeedsYou
        case .accent: .statusWorking
        case .error: .destructive
        case .neutral: .statusIdle
        }
    }

    var style: AnyShapeStyle { AnyShapeStyle(paletteColor.color) }
}

extension StatusTextEmphasis {
    /// 狀態字的顏色。用固定色:列是按鈕時,階層式 `.primary` 會被 tint 染色。
    var style: AnyShapeStyle {
        switch self {
        case .primary: AnyShapeStyle(.palette(.ink))
        case .secondary: AnyShapeStyle(.palette(.inkSecondary))
        }
    }
}
