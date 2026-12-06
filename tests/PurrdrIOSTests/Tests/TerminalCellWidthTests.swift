#if os(iOS)
import PurrdrAgentFeatures
import SwiftTerm
import Testing
import UIKit
@testable import PurrdrFeatures

/// 終端機格寬守門(#998):量測顯示同字級下終端機格寬 = 字型的 advance(SwiftTerm 只把它取整到像素格,
/// 最多多 1/scale pt,約 1%),字距與聊天程式碼區塊一致;所以「看起來比聊天鬆」不是字距、也不該靠 kern 補。
/// 這裡守住「沒人加字距、格寬沒被撐大」,量測輸出見 PR。
@Suite(.serialized)
@MainActor
struct TerminalCellWidthTests {
    private func cellWidth(size: Double) -> CGFloat {
        let view = PurrdrTerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), font: TerminalTypography.font(size: size))
        return view.caretFrame.width / CGFloat(view.cursorCellColumns)
    }

    private func advance(_ font: UIFont) -> CGFloat {
        ("WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW" as NSString).size(withAttributes: [.font: font]).width / 40
    }

    @Test("同一字級下,終端機格寬最多比字型 advance 多一個像素(沒有額外字距)", arguments: [13.0, 14, 15, 16, 17])
    func cellWidthHasNoExtraTracking(size: Double) {
        let pixel = 1 / UIScreen.main.scale
        let width = cellWidth(size: size)
        // 基準用獨立組出的系統等寬字(不經 TerminalTypography),字型被放大或加寬時才量得出差。
        let natural = advance(UIFont.monospacedSystemFont(ofSize: size, weight: .regular))
        #expect(width >= natural - pixel / 2 && width <= natural + pixel, "size \(size):格寬 \(width)、advance \(natural)")
    }

    @Test("預設字級就是系統預設字級下的 footnote(13pt),格寬不超過它的 advance 加一個像素")
    func defaultSizeIsFootnoteAndTight() {
        let large = UITraitCollection(preferredContentSizeCategory: .large)
        let footnote = Double(UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: large).pointSize)
        #expect(TerminalFontSize.default == footnote)
        #expect(footnote == 13)
        let pixel = 1 / UIScreen.main.scale
        let natural = advance(UIFont.monospacedSystemFont(ofSize: footnote, weight: .regular))
        #expect(cellWidth(size: TerminalFontSize.default) <= natural + pixel)
    }
}
#endif
