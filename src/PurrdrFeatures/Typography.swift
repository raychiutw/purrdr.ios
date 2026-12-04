import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// 字型的單一來源(#875、spec #874 §4):行高只由系統 text style 決定。
// - 字型一律來自 text style:SwiftUI 用 `Font.purrdr(_:)`,UIKit 用 `UIFont.purrdr(_:compatibleWith:)`(從 `preferredFont` 的 descriptor 衍生)。
// - 不用 `.system(size:)`、`UIFont.systemFont(ofSize:)`、`monospacedSystemFont(ofSize:)`:實測都會丟掉 text style 的 leading。
// - UIKit 量行高用 `lineAdvance`(= TextKit 實際的行片段高),不用 `lineHeight`。
// - 終端機是唯一例外(`TerminalTypography`):格子行高 = ascent + descent,leading 0。
// 守門:`TypographyUsageTests`(原始碼掃描)、iOS 量測 `TypographyMetricsTests`。

/// 系統 text style(與平台無關的純值,macOS 的 `swift test` 也測得到對應表)。
enum TypographyStyle: String, CaseIterable, Sendable {
    case largeTitle, title, title2, title3, headline, body, callout, subheadline, footnote, caption, caption2
}

/// 字型設計:預設或等寬(SF Mono)。
enum TypographyDesign: Sendable {
    case `default`, monospaced
}

/// 字重:只用到的幾種。
enum TypographyWeight: Sendable {
    case regular, medium, semibold, bold
}

/// 一個文字角色的字型規格:text style + design + weight,不含 pt 數與行高。
struct TypographySpec: Equatable, Sendable {
    var style: TypographyStyle
    var design: TypographyDesign = .default
    var weight: TypographyWeight = .regular
}

/// 文字角色。新增角色只在這裡登記規格;畫面不自己組字級。
enum TextRole: Hashable, Sendable {
    /// 內文。
    case body
    /// 程式碼區塊(Agent 訊息、數學式原文)。
    case codeBlock
    /// 行內程式碼:周圍文字的 text style 加等寬。
    case inlineCode(of: TypographyStyle)
    /// 指令與可拷貝的片段。
    case command
    /// 路徑、指紋等次要識別字。
    case identifier
    /// 聊天列第二行的 session 標題。
    case chatRowTitle
    /// 聊天列第三行的預覽。
    case chatRowPreview
    /// 檔案縮圖上的副檔名標籤。
    case fileBadge
    /// Agent 訊息的 Markdown 標題:1 級 title2 粗體、2 級 title3 粗體、其餘 headline(本來就是 semibold,寫明以免 SwiftUI 的 weight 參數把它改細)。
    case heading(level: Int)

    var spec: TypographySpec {
        switch self {
        case .body: TypographySpec(style: .body)
        case .codeBlock: TypographySpec(style: .callout, design: .monospaced)
        case .inlineCode(let style): TypographySpec(style: style, design: .monospaced)
        case .command: TypographySpec(style: .footnote, design: .monospaced)
        case .identifier: TypographySpec(style: .caption, design: .monospaced)
        case .chatRowTitle: TypographySpec(style: .subheadline, weight: .medium)
        case .chatRowPreview: TypographySpec(style: .footnote)
        case .fileBadge: TypographySpec(style: .caption2, weight: .bold)
        case .heading(let level):
            level <= 1 ? TypographySpec(style: .title2, weight: .bold)
                : level == 2 ? TypographySpec(style: .title3, weight: .bold) : TypographySpec(style: .headline, weight: .semibold)
        }
    }
}

extension TypographyStyle {
    var font: Font.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .body: .body
        case .callout: .callout
        case .subheadline: .subheadline
        case .footnote: .footnote
        case .caption: .caption
        case .caption2: .caption2
        }
    }
}

extension TypographyDesign {
    var font: Font.Design {
        switch self {
        case .default: .default
        case .monospaced: .monospaced
        }
    }
}

extension TypographyWeight {
    var font: Font.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        }
    }
}

extension Font {
    /// 角色的字型:text style 加 design 與 weight,行高跟著 text style。
    static func purrdr(_ role: TextRole) -> Font {
        let spec = role.spec
        return .system(spec.style.font, design: spec.design.font, weight: spec.weight.font)
    }
}

#if canImport(UIKit)
extension TypographyStyle {
    var uiKit: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .body: .body
        case .callout: .callout
        case .subheadline: .subheadline
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        }
    }
}

extension UIFont {
    /// 角色的字型:一律從 `preferredFont` 的 descriptor 衍生,保留 text style 的 leading。
    static func purrdr(_ role: TextRole, compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        let spec = role.spec
        let base = UIFont.preferredFont(forTextStyle: spec.style.uiKit, compatibleWith: traits)
        var descriptor = base.fontDescriptor
        if spec.design == .monospaced, let monospaced = descriptor.withDesign(.monospaced) {
            descriptor = monospaced
        }
        switch spec.weight {
        case .regular: break
        case .bold:
            if let bold = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitBold)) { descriptor = bold }
        case .medium, .semibold:
            let weight: UIFont.Weight = spec.weight == .medium ? .medium : .semibold
            descriptor = descriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        }
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }

    /// 同一個字型(text style、字重、斜體)的等寬版本,保留 leading;行內程式碼用。
    var purrdrMonospaced: UIFont {
        guard let descriptor = fontDescriptor.withDesign(.monospaced) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }

    /// 行距:TextKit 實際的行片段高(`lineHeight` 不含 text style 的 leading)。UIKit 量行數、行高一律用它。
    var lineAdvance: CGFloat { lineHeight + leading }

    /// 第一行比行距多出的高度:leading 是負值時(AX5 的 body),TextKit 第一行不扣 leading(實測 63.25,之後 62.03)。
    var firstLineExtra: CGFloat { max(0, -leading) }
}

/// 終端機的字型與格子高(唯一不走 text style 的文字):字級由使用者調,leading 0,
/// 框線字元(│ ┃ ╭)上下才接得起來;SwiftTerm 的 `lineSpacing` 維持 1.0。
enum TerminalTypography {
    static func font(size: Double, bold: Bool = false) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
    }

    /// 一列的高度,與 SwiftTerm 的算法相同:`ceil(ascent + descent + leading)`(`lineSpacing` 1.0)。
    static func cellHeight(for font: UIFont) -> CGFloat {
        let ctFont = font as CTFont
        return ceil(CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont) + CTFontGetLeading(ctFont))
    }

    /// 這個字級的終端機一列高度;捲動一列的位移用它(#879),不從字級估算。
    static func cellHeight(fontSize: Double) -> Double {
        Double(cellHeight(for: font(size: fontSize)))
    }
}
#endif
