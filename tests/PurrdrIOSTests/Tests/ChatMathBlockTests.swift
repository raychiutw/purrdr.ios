#if os(iOS)
import SwiftMath
import SwiftUI
import Testing
import UIKit
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 聊天列表裡的數學式(#1584):區塊數學式排得出大小、畫得出內容,太寬可橫向捲動,排不出來顯示原文。
@Suite(.serialized)
@MainActor
struct ChatMathBlockTests {
    static let chat = ChatBubbleLayoutTests()
    nonisolated static let sizes: [UIContentSizeCategory] = [.large, .accessibilityExtraExtraExtraLarge]

    static func mathLine(_ latex: String) -> String {
        ConversationLayoutTests.textLine(1, "前文 $a+b$ 行內\n\n$$\(latex)$$\n\n後文")
    }

    /// 視圖畫出來有沒有任何不透明的點。
    static func hasInk(_ view: UIView) -> Bool {
        guard view.bounds.width >= 1, view.bounds.height >= 1 else { return false }
        let width = Int(view.bounds.width), height = Int(view.bounds.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            view.layer.render(in: context)
        }
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 }
    }

    func label(in mounted: ConversationLayoutTests.Mounted) async throws -> MTMathUILabel {
        var found: MTMathUILabel?
        _ = await pollUntil(limit: .seconds(5), interval: .milliseconds(100)) {
            mounted.window.layoutIfNeeded()
            found = ChatBubbleLayoutTests.find(MTMathUILabel.self, in: mounted.window).first
            return (found?.bounds.height ?? 0) > 0
        }
        return try #require(found, "聊天列表裡沒有區塊數學式")
    }

    @Test("區塊數學式有大小、畫得出內容,行內數學式也有圖", arguments: sizes)
    func blockAndInlineAreDrawn(category: UIContentSizeCategory) async throws {
        let mounted = try await Self.chat.mounted(
            lines: [Self.mathLine(#"\sum_{i=1}^{n} a_i"#)], waitingFor: ["前文", "後文"], category: category)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let math = try await label(in: mounted)
        #expect(math.bounds.height >= math.intrinsicContentSize.height - 1 && math.bounds.width >= math.intrinsicContentSize.width - 1,
                "框 \(math.bounds.size),排版大小 \(math.intrinsicContentSize)")
        #expect(math.bounds.height > 0 && math.bounds.width > 0)
        #expect(Self.hasInk(math), "區塊數學式沒畫出東西")
        let before = try Self.chat.text("前文", in: mounted)
        let after = try Self.chat.text("後文", in: mounted)
        let frame = Self.chat.frame(math, in: mounted)
        #expect(frame.minY >= Self.chat.frame(before, in: mounted).maxY && frame.maxY <= Self.chat.frame(after, in: mounted).minY,
                "數學式沒有自己的高度,和前後文重疊:\(frame)")
        let inline = before.attributedText.attribute(.attachment, at: (before.text as NSString).range(of: "\u{FFFC}").location, effectiveRange: nil)
        let attachment = try #require(inline as? NSTextAttachment, "行內數學式沒有附件")
        #expect((attachment.image?.size.width ?? 0) > 0)
    }

    @Test("太寬的區塊數學式可以橫向捲動")
    func wideFormulaScrolls() async throws {
        let mounted = try await Self.chat.mounted(
            lines: [Self.mathLine(Array(repeating: #"a_{1}+b_{2}"#, count: 20).joined(separator: "+"))], waitingFor: ["前文", "後文"])
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let math = try await label(in: mounted)
        var view = math.superview
        while let current = view, !(current is UIScrollView) { view = current.superview }
        let scroll = try #require(view as? UIScrollView)
        #expect(scroll.bounds.width <= mounted.window.bounds.width)
        #expect(scroll.contentSize.width > scroll.bounds.width + 1, "內容 \(scroll.contentSize.width),可見 \(scroll.bounds.width)")
    }

    @Test("排不出來的區塊數學式顯示原文與原因,不是空白")
    func failureShowsSource() async throws {
        let mounted = try await Self.chat.mounted(lines: [Self.mathLine(#"\notacommand{x}"#)], waitingFor: ["前文", "後文"])
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        #expect(MathTypesetting.failureReason(for: #"\notacommand{x}"#) != nil)
        #expect(ChatBubbleLayoutTests.find(MTMathUILabel.self, in: mounted.window).isEmpty)
        let gap = Self.chat.frame(try Self.chat.text("後文", in: mounted), in: mounted).minY
            - Self.chat.frame(try Self.chat.text("前文", in: mounted), in: mounted).maxY
        // 原文一行加原因一行,遠大於兩段之間的間距。
        #expect(gap >= 50, "兩段之間只有 \(gap)pt,原文沒有顯示")
    }
}
#endif
