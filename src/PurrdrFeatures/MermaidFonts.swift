#if canImport(CoreText)
import CoreText
import Foundation
import PurrdrCore

/// pele 量字寬與繪製器畫字用同一套字型，圖的版面才與畫出來的字一致(#771)。
enum MermaidFonts {
    /// 系統字(等寬用系統等寬字),依樣式加粗或斜體。
    static func font(size: Double, style: MermaidTextStyle) -> CTFont {
        let uiType: CTFontUIFontType = style.contains(.monospaced) ? .userFixedPitch : .system
        let base = CTFontCreateUIFontForLanguage(uiType, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        var traits: CTFontSymbolicTraits = []
        if style.contains(.bold) {
            traits.insert(.traitBold)
        }
        if style.contains(.italic) {
            traits.insert(.traitItalic)
        }
        guard !traits.isEmpty else { return base }
        return CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) ?? base
    }

    /// 一行文字的排版寬度(點)。
    static func width(of text: String, size: Double, style: MermaidTextStyle) -> Double {
        let attributed = NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font(size: size, style: style)])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed), nil, nil, nil)
    }
}

extension MermaidTextSpan {
    /// 對應 pele 的樣式位元。
    var textStyle: MermaidTextStyle {
        var style: MermaidTextStyle = []
        if isBold {
            style.insert(.bold)
        }
        if isItalic {
            style.insert(.italic)
        }
        if isMonospaced {
            style.insert(.monospaced)
        }
        return style
    }
}
#endif
