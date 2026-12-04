#if os(iOS)
import PurrdrAgentFeatures
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 聊天列的列字級(#878):AX 字級換行時,session 標題與預覽的行距要等於各自 text style 的行距。
@Suite(.serialized)
@MainActor
struct ChatRowTypographyTests {
    enum Row: String, CaseIterable { case sessionTitle, preview }

    @Test("AX 字級換行時,列的行距等於 text style(標題 subheadline、預覽 footnote)", arguments: Row.allCases)
    func wrappedLinePitchFollowsTextStyle(row: Row) {
        for (size, category) in [
            (DynamicTypeSize.accessibility1, UIContentSizeCategory.accessibilityMedium),
            (.accessibility5, .accessibilityExtraExtraExtraLarge),
        ] {
            let role: TextRole = row == .sessionTitle ? .chatRowTitle : .chatRowPreview
            let expected = UIFont.purrdr(role, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).lineAdvance
            // 列高由文字決定(行數多到超過頭像),多一行的高度差就是行距。
            let pitch = height(row, lines: 5, size: size) - height(row, lines: 4, size: size)
            #expect(abs(pitch - expected) < 0.5, "\(size) \(row):\(pitch) ≠ \(expected)")
        }
    }

    private func height(_ row: Row, lines: Int, size: DynamicTypeSize) -> CGFloat {
        let text = Array(repeating: "Ag", count: lines).joined(separator: "\n")
        var content = ChatRowContent.placeholder(0)
        content.lines = [row == .sessionTitle ? .detail(awayBadge: nil, sessionTitle: text) : .preview(text)]
        let host = UIHostingController(rootView: ChatRowView(content: content).dynamicTypeSize(size))
        return host.sizeThatFits(in: CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude)).height
    }
}
#endif
