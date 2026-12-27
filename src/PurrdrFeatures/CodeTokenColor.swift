import PurrdrCore
import PurrdrDesign

/// 程式碼上色(#769):核心的 token 種類對到色票的 `syntax-*`。
extension CodeTokenKind {
    var paletteColor: PaletteColor {
        switch self {
        case .keyword: .syntaxKeyword
        case .string: .syntaxString
        case .comment: .syntaxComment
        case .number: .syntaxNumber
        case .type: .syntaxType
        case .function: .syntaxFunction
        case .attribute: .syntaxAttribute
        case .meta: .syntaxMeta
        case .literal: .syntaxLiteral
        case .variable: .syntaxVariable
        case .builtIn: .syntaxBuiltIn
        }
    }
}
