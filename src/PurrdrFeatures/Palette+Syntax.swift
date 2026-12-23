import PurrdrCore
import SwiftUI

/// 色票模組的語法色(#769、#1560):獨立於 `PaletteToken`;色值只寫在這裡。
/// 程式碼上色的顏色:每個種類四組值(淺／深／各自增加對比),對區塊背景達 4.5:1／7:1(`CodeHighlighterTests`)。
enum CodeSyntaxPalette {
    static let allKinds: [CodeTokenKind] = [
        .keyword, .string, .comment, .number, .type, .function, .attribute, .meta, .literal, .variable, .builtIn,
    ]

    static func palette(for kind: CodeTokenKind) -> ContrastPalette {
        switch kind {
        case .keyword: pair(0xA3158F, 0xFF7AB2, 0x7A0B6B, 0xFFCEE2)
        case .string: pair(0xB4281C, 0xFF8A7A, 0x8E1B10, 0xFFD1C9)
        case .comment: pair(0x636366, 0xA4A4AB, 0x48484A, 0xDBDBDF)
        case .number: pair(0x1C45C7, 0x8EA8FF, 0x0F2F96, 0xD1DBFF)
        case .type: pair(0x0B6B7A, 0x5DD8E8, 0x074A55, 0xA8EEF7)
        case .function: pair(0x2F5F00, 0x9BDB58, 0x204200, 0xC8F29B)
        case .attribute: pair(0x7C5200, 0xE6B450, 0x5A3B00, 0xF5D993)
        case .meta: pair(0x8A3F00, 0xFFA860, 0x662D00, 0xFFD3A8)
        case .literal: pair(0x6B2FC2, 0xC4A0FF, 0x4E1E96, 0xE4D4FF)
        case .variable: pair(0x005F8F, 0x6FC3F5, 0x004468, 0xB6E1FA)
        case .builtIn: pair(0x9A1F5E, 0xFF8FC0, 0x75103F, 0xFFCEE2)
        }
    }

    static func color(for kind: CodeTokenKind) -> Color {
        palette(for: kind).color
    }

    private static func pair(_ light: Int, _ dark: Int, _ lightHighContrast: Int, _ darkHighContrast: Int) -> ContrastPalette {
        ContrastPalette(
            light: themeColor(light), dark: themeColor(dark),
            lightHighContrast: themeColor(lightHighContrast), darkHighContrast: themeColor(darkHighContrast))
    }

    private static func themeColor(_ rgb: Int) -> ThemeColor {
        ThemeColor(red: UInt8((rgb >> 16) & 0xFF), green: UInt8((rgb >> 8) & 0xFF), blue: UInt8(rgb & 0xFF))
    }
}
