import PurrdrCore
import SwiftUI

/// 程式碼上色的顏色(#769、#1560):獨立於 `PaletteToken`;色值在 `PurrdrDesign` 的表格(`syntax-*`)。
/// 程式碼上色的顏色:每個種類四組值(淺／深／各自增加對比),對區塊背景達 4.5:1／7:1(`CodeHighlighterTests`)。
enum CodeSyntaxPalette {
    static let allKinds: [CodeTokenKind] = [
        .keyword, .string, .comment, .number, .type, .function, .attribute, .meta, .literal, .variable, .builtIn,
    ]

    static func palette(for kind: CodeTokenKind) -> ContrastPalette {
        ContrastPalette(named: name(for: kind))
    }

    static func color(for kind: CodeTokenKind) -> Color {
        palette(for: kind).color
    }

    /// 表格裡的名稱。
    private static func name(for kind: CodeTokenKind) -> String {
        switch kind {
        case .keyword: "syntax-keyword"
        case .string: "syntax-string"
        case .comment: "syntax-comment"
        case .number: "syntax-number"
        case .type: "syntax-type"
        case .function: "syntax-function"
        case .attribute: "syntax-attribute"
        case .meta: "syntax-meta"
        case .literal: "syntax-literal"
        case .variable: "syntax-variable"
        case .builtIn: "syntax-built-in"
        }
    }
}
