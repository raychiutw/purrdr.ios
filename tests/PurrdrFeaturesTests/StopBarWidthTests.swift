#if canImport(AppKit)
import AppKit
@testable import PurrdrFeatures
import SwiftUI
import Testing

/// 工作中膠囊的寬度不隨計時與背景子 Agent 數出現而改變(#943)。
/// 進入聊天後約 0.3 秒才讀到子 Agent 與計時;膠囊貼著內容收縮就會變寬一次。
@MainActor
@Suite("工作中膠囊寬度")
struct StopBarWidthTests {
    private static let proposedWidth: CGFloat = 340

    private func size(
        since: Date?, subagents: Int, type: DynamicTypeSize
    ) -> CGSize {
        let row = StopBarWorkingRow(
            isWriting: false, since: since, subagentCount: subagents, showSubagents: {}
        )
        .environment(\.dynamicTypeSize, type)
        let controller = NSHostingController(rootView: row)
        return controller.sizeThatFits(in: CGSize(width: Self.proposedWidth, height: 1000))
    }

    @Test("預設字級:有沒有計時與子 Agent,寬度都等於給的寬度")
    func widthIsStableAtDefaultSize() {
        let bare = size(since: nil, subagents: 0, type: .large)
        let full = size(since: Date(), subagents: 1, type: .large)
        #expect(bare.width == Self.proposedWidth)
        #expect(full.width == bare.width)
    }

    @Test("XXXL:寬度不變(實測 macOS 在 XXXL 高度不變、沒有真的放大,這條只守「不變」;字級確實放大的守門是下面的 AX 案例與 UI 測試)")
    func widthIsStableAtXXXL() {
        let bare = size(since: nil, subagents: 0, type: .xxxLarge)
        let full = size(since: Date(), subagents: 2, type: .xxxLarge)
        #expect(bare.width == Self.proposedWidth)
        #expect(full.width == bare.width)
    }

    private func narrowSize(type: DynamicTypeSize) -> CGSize {
        let row = StopBarWorkingRow(isWriting: false, since: Date(), subagentCount: 0, showSubagents: {})
            .environment(\.dynamicTypeSize, type)
        let controller = NSHostingController(rootView: row)
        return controller.sizeThatFits(in: CGSize(width: 80, height: 1000))
    }

    /// 膠囊已不含停止鈕(停止鈕在輸入框),macOS 的系統字不隨 Dynamic Type 放大,所以量「AX 字級可以折行、一般字級單行」這個行為本身:
    /// 給很窄的寬度,一般字級只佔一行(截斷),AX 字級折成多行、不截斷(DESIGN.md:支援到 AX5 不截斷)。
    @Test("AX 字級窄寬度時折行(文字不截斷),一般字級維持單行")
    func accessibilitySizesWrapInsteadOfTruncating() {
        let large = narrowSize(type: .large)
        #expect(large.height < 30, "一般字級要單行,實測 \(large.height)")
        for type in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let wrapped = narrowSize(type: type)
            #expect(wrapped.height > large.height, "\(type) 窄寬度沒有折行(\(wrapped.height) vs \(large.height))")
        }
    }

    @Test("AX 字級:寬度不變,子 Agent 出現時高度只往下長")
    func widthIsStableAtAccessibilitySizes() {
        for type in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let bare = size(since: nil, subagents: 0, type: type)
            let full = size(since: Date(), subagents: 2, type: type)
            #expect(bare.width == Self.proposedWidth)
            #expect(full.width == bare.width)
            #expect(full.height >= bare.height)
        }
    }
}
#endif
