#if canImport(UIKit)
import SwiftMath
import UIKit

extension NSAttributedString.Key {
    /// 數學式附件字元上記著原始碼(含分隔符號),給 UI 測試與除錯辨認。
    static let purrdrMathSource = NSAttributedString.Key("purrdr.mathSource")
}

/// 行內數學式排成圖片附件,換在連續文字的附件字元上(#770)。
@MainActor
enum MathAttachment {
    /// 排版成功回傳附件;失敗回傳 nil(文件層已先用 `MathTypesetting.failureReason` 把排不了的留成原始碼)。
    static func make(latex: String, display: Bool, font: UIFont, color: UIColor, traits: UITraitCollection) -> NSTextAttachment? {
        let mode: MTMathUILabelMode = display ? .display : .text
        let resolved = color.resolvedColor(with: traits)
        let math = MTMathImage(latex: latex, fontSize: font.pointSize, textColor: resolved, labelMode: mode, textAlignment: .left)
        let (_, rendered) = math.asImage()
        guard let image = rendered else { return nil }

        let attachment = NSTextAttachment()
        attachment.image = image
        let descent = baselineDescent(latex: latex, fontSize: font.pointSize, mode: mode, size: image.size)
        attachment.bounds = CGRect(x: 0, y: -descent, width: image.size.width, height: image.size.height)
        return attachment
    }

    /// 基線以下的高度:附件往下移這麼多,公式基線才對得上文字基線。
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
