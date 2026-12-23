#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 往上補讀舊頁、釘住閱讀錨的期間,上下 inset 改變(搜尋欄收合、橫幅出現、鍵盤與輸入列長高)時,
/// 讀者看的那一列留在**螢幕上**原來的位置(#1097)。舊頁讀取扣住不放,inset 改變與量測都在扣住期間發生,不靠時間。
@Suite(.serialized)
@MainActor
struct ChatListPinnedInsetTests {
    struct Change: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var topBefore: CGFloat = 0
        var topDuring: CGFloat = 0
        var bottomBefore: CGFloat = 0
        var bottomDuring: CGFloat = 0
        /// 讀取中視窗改成這個尺寸(旋轉)。
        var sizeDuring: CGSize?
    }

    @Test(arguments: [
        Change(testDescription: "搜尋欄收合(上方 inset 縮小)", topBefore: 43),
        Change(testDescription: "橫幅出現(上方 inset 變大)", topDuring: 43),
        Change(testDescription: "鍵盤升起(下方 inset 變大)", bottomDuring: 300),
        Change(testDescription: "鍵盤收起(下方 inset 變小)", bottomBefore: 300),
        Change(testDescription: "輸入列長高", bottomDuring: 66),
        Change(testDescription: "旋轉成橫向", sizeDuring: CGSize(width: 844, height: 390)),
    ])
    func pinnedRowStaysOnScreen(change: Change) async throws {
        let sizing = ChatSelfSizingTests()
        let rig = try await sizing.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(400), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        let root = try #require(rig.mounted.window.rootViewController)
        root.additionalSafeAreaInsets = UIEdgeInsets(top: change.topBefore, left: 0, bottom: change.bottomBefore, right: 0)
        try await sizing.settle(rig)
        // 離頂端兩個畫面:不會自動觸發補讀,舊頁由測試自己讀。
        try await sizing.scrollAsReader(rig, toY: -rig.scroll.adjustedContentInset.top + 2 * rig.scroll.bounds.height)
        let before = try #require(rig.controller.readingAnchorForTesting)
        let insetTop = Double(rig.scroll.adjustedContentInset.top)
        // 前提:這一列整個在可見頂端下方,而且離得夠遠,上方 inset 變大後仍不會被蓋住。
        try #require(before.screenY >= insetTop + Double(change.topDuring), "錨點列太靠近頂端:\(before.screenY) / \(insetTop)")

        await rig.mounted.connection.holdTranscripts()
        let load = Task { await rig.mounted.model.loadOlder() }
        try await sizing.settle(rig)
        try #require(rig.mounted.model.older == .loading)
        try #require(rig.controller.pinnedAnchorForTesting != nil, "讀取中應釘住閱讀錨")

        root.additionalSafeAreaInsets = UIEdgeInsets(top: change.topDuring, left: 0, bottom: change.bottomDuring, right: 0)
        if let size = change.sizeDuring { rig.mounted.window.frame = CGRect(origin: .zero, size: size) }
        try await sizing.settle(rig)
        // 讀取中的任何量測(內容尺寸、列高)都會讓定位再維持一次錨點。
        rig.controller.scrollViewDidScroll(rig.scroll)
        try await sizing.settle(rig)
        let during = try #require(rig.controller.screenY(ofRow: before.id))
        #expect(abs(during - before.screenY) <= 1, "讀取中錨點列在螢幕上移了 \(during - before.screenY)pt")

        await rig.mounted.connection.releaseTranscripts()
        await load.value
        try await sizing.settle(rig)
        let after = try #require(rig.controller.screenY(ofRow: before.id))
        #expect(abs(after - before.screenY) <= 1, "舊頁併入後錨點列在螢幕上移了 \(after - before.screenY)pt")
    }

    @Test("跟隨最新時,上下 inset 改變(搜尋欄、橫幅、鍵盤升降、輸入列、旋轉)後仍貼底,不釘閱讀錨", arguments: [
        Change(testDescription: "搜尋欄收合", topBefore: 43),
        Change(testDescription: "鍵盤升起", bottomDuring: 300),
        Change(testDescription: "鍵盤收起", bottomBefore: 300),
        Change(testDescription: "旋轉成橫向", sizeDuring: CGSize(width: 844, height: 390)),
    ])
    func followingStaysAtBottom(change: Change) async throws {
        let sizing = ChatSelfSizingTests()
        let rig = try await sizing.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(40))
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        let root = try #require(rig.mounted.window.rootViewController)
        root.additionalSafeAreaInsets = UIEdgeInsets(top: change.topBefore, left: 0, bottom: change.bottomBefore, right: 0)
        try await sizing.settle(rig)
        root.additionalSafeAreaInsets = UIEdgeInsets(top: change.topDuring, left: 0, bottom: change.bottomDuring, right: 0)
        if let size = change.sizeDuring { rig.mounted.window.frame = CGRect(origin: .zero, size: size) }
        try await sizing.settle(rig)
        #expect(abs(ChatSelfSizingTests.distanceFromBottom(rig.scroll)) <= 1)
        #expect(rig.controller.pinnedAnchorForTesting == nil)
    }

    @Test("列表還沒完成開啟定位(排不了版、停在頂端)時不自動補讀舊頁;定位到最新後也不讀")
    func noAutomaticOlderPageBeforePositioned() async throws {
        let sizing = ChatSelfSizingTests()
        let layout = ConversationLayoutTests()
        let mounted = try await layout.open(
            window: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(400),
            contentSizeCategory: ChatSelfSizingTests.category, sceneActive: false, paged: true)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await layout.waitForFollow(mounted)
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
        let rig = ChatSelfSizingTests.Rig(mounted: mounted, scroll: scroll, controller: controller)
        controller.setSceneActive(false)
        try await sizing.settle(rig)
        try #require(scroll.contentOffset.y + scroll.adjustedContentInset.top <= scroll.bounds.height, "前提:還停在頂端附近(沒定位到最新)")
        #expect(mounted.model.older == .available)
        #expect(await mounted.connection.transcriptWindowReads.count == 1, "定位前不讀舊頁")
        controller.setSceneActive(true)
        try await sizing.settle(rig)
        #expect(await mounted.connection.transcriptWindowReads.count == 1)
    }

    @Test("內容比畫面短:定位完成後照樣自動補讀舊頁(沒有任何捲動來觸發,#473)", arguments: [true, false])
    func shortContentStillLoadsOlderPage(activeFromStart: Bool) async throws {
        let layout = ConversationLayoutTests()
        let lines = [ConversationLayoutTests.textLine(1, "舊的一句"), ConversationLayoutTests.textLine(2, "新的一句")]
        let split = ConversationLayoutTests.bytes([lines[0]])
        let total = ConversationLayoutTests.bytes(lines)
        // 後台開啟(排不了版):回到前景才定位,定位完成那一刻補查。
        let mounted = try await layout.open(window: lines, sceneActive: activeFromStart, holdsTranscripts: true)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        await mounted.connection.serveTranscript(.init(
            locate: { _ in TranscriptFile(path: ConversationLayoutTests.path, size: total) },
            window: { _, end, _, _ in
                end > split
                    ? TranscriptChunk(start: split, end: total, lines: [lines[1]])
                    : TranscriptChunk(start: 0, end: split, lines: [lines[0]])
            },
            tail: { _, _, _, _ in TranscriptTailRead(tail: .shrank(size: total), size: total) }))
        await mounted.connection.releaseTranscripts()
        try await layout.waitForFollow(mounted)
        if !activeFromStart {
            let sizing = ChatSelfSizingTests()
            let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
            let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
            try await sizing.settle(ChatSelfSizingTests.Rig(mounted: mounted, scroll: scroll, controller: controller))
            #expect(await mounted.connection.transcriptWindowReads.count == 1, "定位前不讀舊頁")
            // 已經停在最底(內容短,最底就是最頂):回到前景時定位不必移動,沒有任何捲動事件,只剩收斂後的補查。
            let delegate = scroll.delegate
            scroll.delegate = nil
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
            scroll.delegate = delegate
            controller.setSceneActive(true)
        }
        _ = await pollUntil(limit: .seconds(5)) {
            await mounted.connection.transcriptWindowReads.count == 2 && mounted.model.older == .reachedStart
        }
        #expect(mounted.model.older == .reachedStart)
        #expect(await mounted.connection.transcriptWindowReads.count == 2)
    }
}
#endif
