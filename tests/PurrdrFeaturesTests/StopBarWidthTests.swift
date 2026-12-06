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
        ) {
            Text(verbatim: "Stop")
        }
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

    @Test("AX5:寬度不變,子 Agent 出現時高度只往下長、文字不截斷")
    func widthIsStableAtAX5() {
        let large = size(since: nil, subagents: 0, type: .large)
        let bare = size(since: nil, subagents: 0, type: .accessibility5)
        let full = size(since: Date(), subagents: 2, type: .accessibility5)
        #expect(bare.height > large.height, "字級沒有真的變大,斷言會恆真")
        #expect(bare.width == Self.proposedWidth)
        #expect(full.width == bare.width)
        #expect(full.height >= bare.height)
    }

    @Test("AX1～AX3:字級每一級都真的變大(先斷言高度變了),寬度仍不變")
    func widthIsStableAtAccessibilitySizes() {
        let large = size(since: nil, subagents: 0, type: .large)
        for type in [DynamicTypeSize.accessibility1, .accessibility3] {
            let bare = size(since: nil, subagents: 0, type: type)
            let full = size(since: Date(), subagents: 1, type: type)
            #expect(bare.height > large.height, "\(type) 字級沒有真的變大,斷言會恆真")
            #expect(bare.width == Self.proposedWidth)
            #expect(full.width == bare.width)
        }
    }
}
#endif
