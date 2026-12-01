#if canImport(UIKit)
import SwiftMath
import UIKit

extension NSAttributedString.Key {
    /// 數學式附件字元上記著原始碼(含分隔符號),拷貝為 Markdown 與 VoiceOver 用。
    static let purrdrMathSource = NSAttributedString.Key("purrdr.mathSource")
}

/// 行內數學式排成圖片附件,給合併文字元件(#768)換在文字裡(#770)。
@MainActor
enum MathAttachment {
    /// 排版成功回傳一個附件字元;失敗回傳 nil,呼叫端保留原始碼文字並顯示原因(`MathTypesetting.failureReason`)。
    static func make(latex: String, display: Bool, font: UIFont, color: UIColor, traits: UITraitCollection) -> NSAttributedString? {
        guard MathTypesetting.failureReason(for: latex) == nil else { return nil }
        let mode: MTMathUILabelMode = display ? .display : .text
        let resolved = color.resolvedColor(with: traits)
        let math = MTMathImage(latex: latex, fontSize: font.pointSize, textColor: resolved, labelMode: mode, textAlignment: .left)
        let (_, rendered) = math.asImage()
        guard let image = rendered else { return nil }

        let attachment = NSTextAttachment()
        attachment.image = image
        let descent = baselineDescent(latex: latex, fontSize: font.pointSize, mode: mode, size: image.size)
        attachment.bounds = CGRect(x: 0, y: -descent, width: image.size.width, height: image.size.height)

        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttribute(.purrdrMathSource, value: MathTypesetting.source(latex: latex, display: display), range: NSRange(location: 0, length: result.length))
        return result
    }

    /// 基線以下的高度:附件要往下移這麼多,文字基線才對得上。
    private static func baselineDescent(latex: String, fontSize: CGFloat, mode: MTMathUILabelMode, size: CGSize) -> CGFloat {
        let label = MTMathUILabel()
        label.latex = latex
        label.fontSize = fontSize
        label.labelMode = mode
        label.frame = CGRect(origin: .zero, size: size)
        label.layoutIfNeeded()
        return label.displayList?.descent ?? 0
    }
}
#endif
