#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 建議卡的渲染量測(#992):寬度足夠時不被 SwiftUI 截成「…」;太長才在一行截斷;鍵盤讓位的一行版 AX 字級也是一行。
/// 以真正的 `PromptSuggestionText`／`PromptSuggestionView` 放進 UIHostingController 量渲染後的高度。
@Suite(.serialized)
@MainActor
struct PromptSuggestionMeasureTests {
    private static let fits = "確認 beta 發行結果,並把 CHANGELOG 補齊"
    private static let overlong = String(repeating: "確認 beta 發行結果,", count: 12)

    private func height<Content: View>(_ view: Content, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let controller = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 800))
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// 同樣的字不限行數時的高度(= 完整內容需要的高度)。
    private func fullHeight(_ text: String, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        height(Text(verbatim: text).font(.subheadline).multilineTextAlignment(.leading), width: width, size: size)
    }

    @Test("寬度足夠的一行建議:渲染高度等於完整內容的高度(沒被截斷)")
    func fittingTextIsNotTruncated() {
        let shown = height(PromptSuggestionText(suggestion: Self.fits), width: 360, size: .large)
        let full = fullHeight(Self.fits, width: 360, size: .large)
        #expect(shown == full, "寬 360pt 放得下的建議被截斷:\(shown) < \(full)")
    }

    @Test("太長的建議固定一行:只到一行高(其餘截斷),不長成多行")
    func overlongTextStaysOneLine() {
        let shown = height(PromptSuggestionText(suggestion: Self.overlong), width: 240, size: .large)
        let one = fullHeight("確認", width: 240, size: .large)
        let full = fullHeight(Self.overlong, width: 240, size: .large)
        #expect(full > one * 1.5, "前提:這段字不限行數應該是多行")
        #expect(shown == one, "應固定一行:\(shown) vs 一行 \(one)")
    }

    @Test("完整卡片的 AX 字級完整換行;鍵盤讓位的一行版 AX 字級仍是一行")
    func accessibilitySizeWrapsOnlyInFullCard() {
        let size = DynamicTypeSize.accessibility3
        let one = fullHeight("確認", width: 300, size: size)
        let full = height(PromptSuggestionText(suggestion: Self.overlong), width: 300, size: size)
        let compact = height(PromptSuggestionText(suggestion: Self.overlong, isCompact: true), width: 300, size: size)
        #expect(full > one * 1.5, "完整卡片 AX 字級應換行:\(full) vs \(one)")
        #expect(compact == one, "一行版 AX 字級應是一行:\(compact) vs \(one)")
    }

    @Test("整張建議卡一行版在 AX 字級:長建議的高度與短建議一樣(一行,填入留在右側)")
    func compactCardStaysOneLineAtAccessibilitySize() {
        let size = DynamicTypeSize.accessibility3
        let long = height(PromptSuggestionView(suggestion: Self.overlong, isCompact: true) {}, width: 360, size: size)
        let short = height(PromptSuggestionView(suggestion: "確認", isCompact: true) {}, width: 360, size: size)
        #expect(long == short, "一行版長建議長成多行:\(long) vs \(short)")
    }
}
#endif
