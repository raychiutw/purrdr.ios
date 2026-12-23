@testable import PurrdrDesign
@testable import PurrdrFeatures
import SwiftUI

/// 測試看整張色票(含底色);畫面的 `PaletteToken` 只剩前景與控制項填色(#1596)。
extension Token {
    /// 色票清單的 34 個(其後是舊介面、流量、語法與小工具色)。
    static var paletteCases: [Token] { Array(allCases.prefix(34)) }

    private var design: TransitionColor { TransitionPalette.color(rawValue) }

    var role: ColorRole { design.role }
    var backgrounds: [Token] { design.backgrounds.compactMap(Token.init(rawValue:)) }
    var values: ContrastPalette { ContrastPalette(design.shade, systemInDark: design.systemInDark, token: rawValue) }
    var elevatedValues: ContrastPalette { ContrastPalette(design.elevated, systemInDark: design.systemInDark, token: rawValue) }
    var underlays: (tokens: [Token], minimum: Double) {
        (design.standsOutFrom.compactMap(Token.init(rawValue:)), design.standsOutMinimum)
    }
}
