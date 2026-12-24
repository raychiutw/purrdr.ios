#if os(iOS)
import PurrdrAgentFeatures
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
        (.heading(level: 1), 28), (.heading(level: 2), 25), (.heading(level: 3), 22),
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

    // MARK: - Agent 訊息的行內程式碼與區塊節奏(#877)

    @Test("整行只有行內程式碼的那一行,行高等於內文行(Large 22、XXXL 29)", arguments: [Size.large, .xxxLarge])
    func wholeLineInlineCodeMatchesBody(size: Size) {
        let expected: CGFloat = size == .large ? 22 : 29
        for markdown in ["Intro text\n\n`whole line code`\n\nOutro text", "Intro text\n\n**`bold code`**\n\nOutro text"] {
            let heights = markdownLineHeights(markdown, size: size)
            #expect(heights.count == 3, "\(markdown):\(heights)")
            #expect(heights.count == 3 && Self.near(heights[1], expected), "\(size) \(markdown):\(heights) ≠ \(expected)")
        }
    }

    @Test("文字段的上緣與下緣留白相同:程式碼區塊、表格上下的間距才相等(誤差 < 0.5pt)", arguments: [Size.large, .xxxLarge])
    func segmentTopAndBottomSpaceMatch(size: Size) {
        let samples = [
            "A paragraph before the code block.",
            "First paragraph.\n\nSecond paragraph wraps onto a new line because it is long enough to wrap.",
            "## Heading at the end",
            "Intro\n\n- one\n- two",
            "Ends with `inline code`",
            "`whole line code`",
        ]
        for sample in samples {
            let space = segmentInkSpace(sample, size: size)
            #expect(Self.near(space.top, space.bottom), "\(size) \(sample.prefix(12)):上 \(space.top)、下 \(space.bottom)")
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

    @Test("終端機沒有偏好時的系統字級取 footnote 點數(#998):系統預設字級下 13pt,比 #918 的 subheadline 再小一級")
    func terminalDefaultFollowsFootnote() {
        let footnote = Double(UIFont.preferredFont(forTextStyle: .footnote).pointSize)
        #expect(TerminalFontSize.footnotePoints() == footnote)
        #expect(UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize == 13)
    }

    @Test("字級選單標題帶目前點數(#998)")
    func fontSizeMenuTitleShowsCurrentLevel() {
        #expect(FontSizeMenu.levelTitle(13) == "Current: 13 pt")
        #expect(FontSizeMenu.levelTitle(14.4) == "Current: 14 pt")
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

    /// 文字段在畫面上的高度(與 `MarkdownTextSegmentView.sizeThatFits` 相同)裡,第一行字頂之上與最後一行字底之下的留白。
    /// 字頂 = 基線 − ascender、字底 = 基線 − descender(該行實際字型),與 SwiftUI 區塊的外框對齊方式相同。
    private func segmentInkSpace(_ text: String, size: Size) -> (top: CGFloat, bottom: CGFloat) {
        let view = MarkdownSegmentTextView(frame: .zero, textContainer: nil)
        view.configureForReading()
        // 實機是 3x;不在視窗裡時 displayScale 是 1,高度會進位到整點。
        view.traitOverrides.displayScale = 3
        let document = MarkdownTextDocument(blocks: Markdown.parse(text))
        view.show(document, category: size.category)
        let attributed = view.attributedText ?? NSAttributedString()
        let width: CGFloat = 300
        let height = view.readingSize(forWidth: width).height
        let lineCount = { (frameHeight: CGFloat) -> [(baseline: CGFloat, font: UIFont)] in
            view.frame = CGRect(x: 0, y: 0, width: width, height: frameHeight)
            view.layoutIfNeeded()
            guard let layout = view.textLayoutManager, let storage = layout.textContentManager else { return [] }
            layout.ensureLayout(for: layout.documentRange)
            var lines: [(baseline: CGFloat, font: UIFont)] = []
            layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
                let paragraphStart = storage.offset(from: storage.documentRange.location, to: fragment.rangeInElement.location)
                for line in fragment.textLineFragments {
                    let offset = min(paragraphStart + line.characterRange.location, max(attributed.length - 1, 0))
                    let font = attributed.attribute(.font, at: offset, effectiveRange: nil) as? UIFont ?? .preferredFont(forTextStyle: .body)
                    lines.append((fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + line.glyphOrigin.y, font))
                }
                return true
            }
            return lines
        }
        let unconstrained = lineCount(2000).count
        let lines = lineCount(height)
        #expect(lines.count == unconstrained, "畫面高度不能少排一行:\(text.prefix(12)) \(lines.count) ≠ \(unconstrained)")
        guard let first = lines.first, let last = lines.last else { return (0, 0) }
        let top = first.baseline - first.font.ascender
        let bottom = height - (last.baseline - last.font.descender)
        return (top, bottom)
    }

    private func markdownLineHeights(_ text: String, size: Size) -> [CGFloat] {
        let view = MarkdownSegmentTextView(frame: .zero, textContainer: nil)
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
