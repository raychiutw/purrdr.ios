#if os(iOS)
import PurrdrCore
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 字型 token 的行距量測(#875、spec #874 §2):把模擬器實測寫成測試,換 iOS 版本時系統行為變了會發現。
/// 期望值取自 HIG Typography 的 iOS 表格(size/leading pt),不是由程式碼推算。
@Suite(.serialized)
@MainActor
struct TypographyMetricsTests {
    enum Size: String, CaseIterable {
        case large, xxxLarge, ax5

        var category: UIContentSizeCategory {
            switch self {
            case .large: .large
            case .xxxLarge: .extraExtraExtraLarge
            case .ax5: .accessibilityExtraExtraExtraLarge
            }
        }

        var dynamicType: DynamicTypeSize {
            switch self {
            case .large: .large
            case .xxxLarge: .xxxLarge
            case .ax5: .accessibility5
            }
        }

        var traits: UITraitCollection { UITraitCollection(preferredContentSizeCategory: category) }
    }

    private static func near(_ actual: CGFloat, _ expected: CGFloat, tolerance: CGFloat = 0.5) -> Bool {
        abs(actual - expected) < tolerance
    }

    // MARK: - token 的行距等於 HIG

    @Test("角色字型的行距等於 HIG 表格(Large)", arguments: [
        (TextRole.body, 22.0), (.codeBlock, 21), (.inlineCode(of: .body), 22), (.command, 18), (.identifier, 16),
        (.chatRowTitle, 20), (.chatRowPreview, 18), (.fileBadge, 13),
    ] as [(TextRole, CGFloat)])
    func roleLineAdvanceMatchesHIG(role: TextRole, expected: CGFloat) {
        let font = UIFont.purrdr(role, compatibleWith: Size.large.traits)
        #expect(Self.near(font.lineAdvance, expected), "\(role):\(font.lineAdvance)")
    }

    @Test("body 的行距隨字級:Large 22、XXXL 29、AX5 62(HIG)")
    func bodyLineAdvanceFollowsDynamicType() {
        let expected: [Size: CGFloat] = [.large: 22, .xxxLarge: 29, .ax5: 62]
        for (size, value) in expected {
            let font = UIFont.purrdr(.body, compatibleWith: size.traits)
            #expect(Self.near(font.lineAdvance, value), "\(size):\(font.lineAdvance)")
        }
    }

    @Test("等寬與加粗衍生保留 text style 的 leading;pt 數建立的等寬字型 leading 是 0(規則的理由)")
    func derivedFontsKeepLeading() throws {
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: Size.large.traits)
        #expect(body.leading > 1)
        #expect(Self.near(body.purrdrMonospaced.leading, body.leading, tolerance: 0.05))
        let boldDescriptor = try #require(body.fontDescriptor.withSymbolicTraits(.traitBold))
        let bold = UIFont(descriptor: boldDescriptor, size: body.pointSize)
        #expect(Self.near(bold.purrdrMonospaced.leading, body.leading, tolerance: 0.05))
        #expect(UIFont.monospacedSystemFont(ofSize: 17, weight: .regular).leading == 0)
        // `lineHeight` 不含 leading:量行數只能用 lineAdvance。
        #expect(body.lineAdvance - body.lineHeight > 1)
    }

    // MARK: - SwiftUI 與 UIKit 的行距相同

    @Test("SwiftUI Text 的行距等於同角色 UIFont 的 lineAdvance", arguments: Size.allCases)
    func swiftUILinePitchMatchesUIKit(size: Size) {
        for role in [TextRole.body, .codeBlock, .command, .chatRowTitle] {
            let pitch = swiftUILinePitch(role: role, size: size)
            let advance = UIFont.purrdr(role, compatibleWith: size.traits).lineAdvance
            #expect(Self.near(pitch, advance), "\(size) \(role):SwiftUI \(pitch)、UIKit \(advance)")
        }
    }

    // MARK: - Agent 訊息(UITextView)

    @Test("Agent 訊息內文的行高等於 body 行距;繁中、英文與混排相同", arguments: Size.allCases)
    func markdownParagraphLinesMatchBody(size: Size) {
        let font = UIFont.purrdr(.body, compatibleWith: size.traits)
        let advance = font.lineAdvance
        // AX5 的 body leading 是負值(-1.2):第一行仍佔完整的 `lineHeight`,第二行起才是 lineAdvance。
        let firstLine = max(font.lineHeight, advance)
        let samples = [
            "The quick brown fox jumps over the lazy dog again and again until the line wraps several times.",
            "敏捷的棕色狐狸跳過懶惰的狗，一次又一次，直到這一段文字換行好幾次為止，看看每一行的高度。",
            "混排 mixed 文字 with English 與中文，換行 several 次 to check 每一行 line height 一樣。",
        ]
        for sample in samples {
            let heights = markdownLineHeights(sample, size: size)
            #expect(heights.count >= 2, "要換行才量得到行距:\(sample)")
            for (index, height) in heights.enumerated() {
                let expected = index == 0 ? firstLine : advance
                #expect(Self.near(height, expected), "\(size) \(sample.prefix(8)):\(heights) ≠ \(expected)")
            }
        }
    }

    // MARK: - 終端機例外

    @Test("終端機格子高 = ascent + descent(leading 0);16pt 是 20")
    func terminalCellHeight() {
        let font = TerminalTypography.font(size: 16)
        #expect(font.leading == 0)
        #expect(TerminalTypography.cellHeight(for: font) == 20)
        #expect(TerminalTypography.font(size: 16, bold: true).fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        // 捲動一列的位移用這個值(#879);SwiftTerm 的 `lineSpacing` 維持 1.0,格子高不另乘倍數。
        #expect(TerminalTypography.cellHeight(fontSize: 8) == 10)
        #expect(TerminalTypography.cellHeight(fontSize: 16) == 20)
        #expect(TerminalTypography.cellHeight(fontSize: 28) == 34)
    }

    // MARK: - 量測

    /// 兩行與一行 Text 的高度差:第 n 行到第 n+1 行的距離。
    private func swiftUILinePitch(role: TextRole, size: Size) -> CGFloat {
        func height(_ text: String) -> CGFloat {
            let host = UIHostingController(rootView: Text(verbatim: text).font(.purrdr(role)).dynamicTypeSize(size.dynamicType))
            return host.sizeThatFits(in: CGSize(width: 2000, height: CGFloat.greatestFiniteMagnitude)).height
        }
        return height("Ag\nAg\nAg") - height("Ag\nAg")
    }

    private func markdownLineHeights(_ text: String, size: Size) -> [CGFloat] {
        let view = MarkdownSegmentTextView(usingTextLayoutManager: true)
        view.configureForReading()
        view.frame = CGRect(x: 0, y: 0, width: 240, height: 2000)
        let document = MarkdownTextDocument(blocks: Markdown.parse(text))
        view.attributedText = MarkdownTextAttributes.attributedString(for: document, traits: size.traits)
        view.layoutIfNeeded()
        guard let layout = view.textLayoutManager else { return [] }
        layout.ensureLayout(for: layout.documentRange)
        var heights: [CGFloat] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
            heights += fragment.textLineFragments.map(\.typographicBounds.height)
            return true
        }
        return heights
    }
}
#endif
