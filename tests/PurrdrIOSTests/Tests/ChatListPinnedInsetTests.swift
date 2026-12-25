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
        await rig.settle()
        // 離頂端兩個畫面:不會自動觸發補讀,舊頁由測試自己讀。
        await rig.scrollAsReader(toY: -rig.scroll.adjustedContentInset.top + 2 * rig.scroll.bounds.height)
        let before = try #require(rig.controller.readingAnchorForTesting)
        let insetTop = Double(rig.scroll.adjustedContentInset.top)
        // 前提:這一列整個在可見頂端下方,而且離得夠遠,上方 inset 變大後仍不會被蓋住。
        try #require(before.screenY >= insetTop + Double(change.topDuring), "錨點列太靠近頂端:\(before.screenY) / \(insetTop)")

        await rig.mounted.connection.holdTranscripts()
        let load = Task { await rig.mounted.model.loadOlder() }
        await rig.arrive("舊頁開始讀取", allowingOlderLoad: true) { rig.mounted.model.older == .loading }
        try #require(rig.mounted.model.older == .loading)
        try #require(rig.controller.pinnedAnchorForTesting != nil, "讀取中應釘住閱讀錨")

        await apply(change, to: rig, root: root, allowingOlderLoad: true)
        // 讀取中的任何量測(內容尺寸、列高)都會讓定位再維持一次錨點。
        rig.controller.scrollViewDidScroll(rig.scroll)
        await rig.settle(allowingOlderLoad: true)
        let during = try #require(rig.controller.screenY(ofRow: before.id))
        #expect(abs(during - before.screenY) <= 1, "讀取中錨點列在螢幕上移了 \(during - before.screenY)pt")

        await rig.mounted.connection.releaseTranscripts()
        await load.value
        await rig.settle()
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
        await rig.settle()
        await apply(change, to: rig, root: root)
        #expect(abs(ChatSelfSizingTests.distanceFromBottom(rig.scroll)) <= 1)
        #expect(rig.controller.pinnedAnchorForTesting == nil)
    }

    /// 改上下 inset 或視窗尺寸,等列表真的收到(經 SwiftUI,晚一步)再等停穩。
    private func apply(_ change: Change, to rig: ChatListStage, root: UIViewController, allowingOlderLoad: Bool = false) async {
        let before = (rig.scroll.adjustedContentInset, rig.scroll.bounds.size)
        let changes = change.topDuring != change.topBefore || change.bottomDuring != change.bottomBefore || change.sizeDuring != nil
        root.additionalSafeAreaInsets = UIEdgeInsets(top: change.topDuring, left: 0, bottom: change.bottomDuring, right: 0)
        if let size = change.sizeDuring { rig.mounted.window.frame = CGRect(origin: .zero, size: size) }
        await rig.arrive("inset 或視窗尺寸改變", allowingOlderLoad: allowingOlderLoad) {
            !changes || rig.scroll.adjustedContentInset != before.0 || rig.scroll.bounds.size != before.1
        }
    }

    @Test("下拉重新整理的轉圈還在時量到的錨,轉圈收起後讀者那一列回到原位,不差一截轉圈的高度")
    func anchorMeasuredWhileRefreshingDoesNotKeepTheSpinnerGap() async throws {
        let sizing = ChatSelfSizingTests()
        let lines = ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(40)
        let rig = try await sizing.rig(lines: lines)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        await rig.settle()
        await rig.scrollAsReader(toY: -rig.scroll.adjustedContentInset.top)
        let before = try #require(rig.controller.readingAnchorForTesting)
        let insetBefore = rig.scroll.adjustedContentInset.top
        let spinner = try #require(rig.scroll.refreshControl)

        // 手指下拉再放開:轉圈出現,UIKit 把上方 inset 撐開一截,列表停在轉圈下方。
        spinner.beginRefreshing()
        rig.controller.scrollViewWillBeginDragging(rig.scroll)
        rig.scroll.setContentOffset(CGPoint(x: 0, y: -(insetBefore + spinner.bounds.height)), animated: false)
        rig.controller.scrollViewDidEndDragging(rig.scroll, willDecelerate: false)
        await rig.settle()
        try #require(rig.scroll.adjustedContentInset.top > insetBefore + 1, "前提:轉圈撐開了上方 inset")
        let pulled = try #require(rig.controller.screenY(ofRow: before.id))
        try #require(pulled > before.screenY + 1, "前提:轉圈把列往下推了")

        // 重新讀到多一行的內容。
        let appended = lines + [ConversationLayoutTests.textLine(9999, "重新整理後的新訊息")]
        let total = ConversationLayoutTests.bytes(appended)
        await rig.mounted.connection.serveTranscript(.init(
            locate: { _ in TranscriptFile(path: ConversationLayoutTests.path, size: total) },
            window: { _, _, _, _ in TranscriptChunk(start: 0, end: total, lines: appended) },
            tail: { _, _, _, _ in TranscriptTailRead(tail: .shrank(size: total), size: total) }))
        // 重新整理會重讀一次 Agent 快照。
        await rig.mounted.connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        // 扣住讀完對話紀錄之後的畫面判讀:內容已套用(錨已量),重新整理還沒結束、轉圈還在。
        await rig.mounted.connection.stub(.paneScreenState, failure: FakeHostConnectionError.unsupported)
        await rig.mounted.connection.hold("pane.screen_state")
        let rows = rig.scroll.numberOfItems(inSection: 0)
        // 測試沒有 app 宿主,`sendActions` 送不到 `UIAction`,直接呼叫控制器的重新整理。
        rig.controller.refresh()
        try #require(await pollUntil(limit: .seconds(30)) {
            rig.mounted.window.layoutIfNeeded()
            return await rig.mounted.connection.heldCount == 1 && rig.scroll.numberOfItems(inSection: 0) > rows
        }, "重新整理沒有停在套用之後,banner=\(String(describing: rig.mounted.model.banner))")
        await rig.settle(allowingOlderLoad: true)
        try #require(spinner.isRefreshing, "前提:轉圈還在")
        try #require(rig.scroll.adjustedContentInset.top > insetBefore + 1, "前提:轉圈仍撐著上方 inset")
        let anchor = try #require(rig.controller.pinnedAnchorForTesting, "前提:套用時量了錨")
        try #require(
            anchor.screenY >= Double(rig.scroll.adjustedContentInset.top),
            "前提:錨量的是轉圈撐開時的位置:\(anchor.screenY)")

        await rig.mounted.connection.releaseHeld()
        try #require(await pollUntil {
            rig.mounted.window.layoutIfNeeded()
            return !spinner.isRefreshing
        })
        await rig.settle()
        // 收起後上方的橫幅可能長高(inset 不一定回到原值),所以比的是列離上方 inset 多遠;並貼在頂端、沒有多出轉圈那一截。
        let insetAfter = rig.scroll.adjustedContentInset.top
        let after = try #require(rig.controller.screenY(ofRow: before.id))
        #expect(
            abs((after - insetAfter) - (before.screenY - insetBefore)) <= 1,
            "重新整理後列離頂端差了 \((after - insetAfter) - (before.screenY - insetBefore))pt(轉圈時推下 \(pulled - before.screenY)pt)")
        #expect(abs(rig.scroll.contentOffset.y + insetAfter) <= 1, "停在頂端:\(rig.scroll.contentOffset.y) / \(insetAfter)")
    }

    @Test("驗收量測的 drift 用螢幕位置:讀取舊頁中上方 inset 改變、列在螢幕上沒移動,drift 是 0")
    func readingDriftIsMeasuredOnScreen() async throws {
        let sizing = ChatSelfSizingTests()
        let rig = try await sizing.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(400), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        await rig.settle()
        await rig.scrollAsReader(toY: -rig.scroll.adjustedContentInset.top + 2 * rig.scroll.bounds.height)
        await rig.mounted.connection.holdTranscripts()
        let load = Task { await rig.mounted.model.loadOlder() }
        await rig.arrive("舊頁開始讀取", allowingOlderLoad: true) { rig.mounted.model.older == .loading }
        try #require(rig.controller.pinnedAnchorForTesting != nil, "讀取中應釘住閱讀錨")
        // 量一次並回傳 value;SwiftUI 更新會把開關設回去,每次量之前重設。
        func measure() -> String {
            rig.controller.tracksReadingDrift = true
            rig.controller.scrollViewDidScroll(rig.scroll)
            return rig.scroll.accessibilityValue ?? ""
        }
        let baseline = measure()
        try #require(baseline.hasPrefix("drift=0.0 "), "前提:基準已設:\(baseline)")
        let insetTop = rig.scroll.adjustedContentInset.top
        // 改 inset 的過程中不取樣(還原在下一輪才做,中間那一瞬不算);只比最後停下的位置。
        rig.controller.tracksReadingDrift = false
        let root = try #require(rig.mounted.window.rootViewController)
        root.additionalSafeAreaInsets = UIEdgeInsets(top: 43, left: 0, bottom: 0, right: 0)
        await rig.arrive("上方 inset 改變", allowingOlderLoad: true) { rig.scroll.adjustedContentInset.top > insetTop + 1 }
        let value = measure()
        try #require(rig.scroll.adjustedContentInset.top > insetTop + 1)
        try #require(value.contains(String(format: "insetTop=%.1f", rig.scroll.adjustedContentInset.top)), "前提:量到的是 inset 改變之後:\(value)")
        #expect(value.hasPrefix("drift=0.0 "), "\(value)")
        await rig.mounted.connection.releaseTranscripts()
        await load.value
    }

    @Test("列表還沒完成開啟定位(排不了版、停在頂端)時不自動補讀舊頁;定位到最新後也不讀")
    func noAutomaticOlderPageBeforePositioned() async throws {
        let layout = ConversationLayoutTests()
        let mounted = try await layout.open(
            window: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(400),
            contentSizeCategory: ChatSelfSizingTests.category, sceneActive: false, paged: true)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await layout.waitForFollow(mounted)
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
        controller.setSceneActive(false)
        // 明確條件:有舊頁可讀時的檢查跑過了。要不要讀是在那次檢查裡同步決定的,之後讀計數就是定論。
        try #require(await pollUntil { controller.olderPageChecksForTesting > 0 })
        try #require(!controller.allowsAutomaticOlderPageForTesting, "前提:還沒定位")
        #expect(mounted.model.older == .available)
        #expect(controller.olderPageLoadsForTesting == 0, "定位前不讀舊頁")
        let checksBeforePositioning = controller.olderPageChecksForTesting
        // 畫面的 scenePhase 還是背景,SwiftUI 更新時會把控制器設回去;每次都重新設成前景直到定位完成。
        try #require(await pollUntil {
            controller.setSceneActive(true)
            return controller.allowsAutomaticOlderPageForTesting && controller.olderPageChecksForTesting > checksBeforePositioning
        })
        #expect(controller.olderPageLoadsForTesting == 0)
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
            let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
            let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
            try #require(await pollUntil { controller.olderPageChecksForTesting > 0 })
            // 等排版靜下來(上限只防卡死),下面才能手動擺好位移。
            await ChatListStage(window: mounted.window, scroll: scroll, controller: controller).settle()
            #expect(controller.olderPageLoadsForTesting == 0, "定位前不讀舊頁")
            // 已經停在最底(內容短,最底就是最頂):回到前景時定位不必移動,沒有任何捲動事件,只剩收斂後的補查。
            let delegate = scroll.delegate
            scroll.delegate = nil
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
            scroll.delegate = delegate
            controller.setSceneActive(true)
        }
        _ = await pollUntil {
            await mounted.connection.transcriptWindowReads.count == 2 && mounted.model.older == .reachedStart
        }
        #expect(mounted.model.older == .reachedStart)
        #expect(await mounted.connection.transcriptWindowReads.count == 2)
    }

    @Test("定位被擋住(在背景)時,由內容尺寸改變的量測完成開啟定位,照樣補查舊頁")
    func olderPageCheckedWhenContentSizeChangeSettlesOpening() async throws {
        let layout = ConversationLayoutTests()
        let lines = [ConversationLayoutTests.textLine(1, "舊的一句"), ConversationLayoutTests.textLine(2, "新的一句")]
        let split = ConversationLayoutTests.bytes([lines[0]])
        let total = ConversationLayoutTests.bytes(lines)
        let mounted = try await layout.open(window: lines, sceneActive: false, holdsTranscripts: true)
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
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
        try #require(await pollUntil { controller.olderPageChecksForTesting > 0 })
        await ChatListStage(window: mounted.window, scroll: scroll, controller: controller).settle()
        try #require(!controller.allowsAutomaticOlderPageForTesting, "前提:還沒定位")
        #expect(controller.olderPageLoadsForTesting == 0)

        // 沒有捲動事件(delegate 拿掉)、定位被擋(背景):只剩內容尺寸改變的量測(`contentSizeChanged`)。
        // 短內容貼著底部排,可見高度一變(下方輸入列長高;位移仍在頂端,離底 0),內容高度就跟著變。
        let delegate = scroll.delegate
        scroll.delegate = nil
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
        let contentHeight = scroll.contentSize.height
        let root = try #require(mounted.window.rootViewController)
        root.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 66, right: 0)
        try #require(await pollUntil {
            mounted.window.layoutIfNeeded()
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
            return scroll.contentSize.height != contentHeight && controller.allowsAutomaticOlderPageForTesting
        }, "前提:內容尺寸改變的量測完成了開啟定位(\(contentHeight) → \(scroll.contentSize.height))")
        scroll.delegate = delegate
        _ = await pollUntil {
            await mounted.connection.transcriptWindowReads.count == 2 && mounted.model.older == .reachedStart
        }
        #expect(mounted.model.older == .reachedStart)
        #expect(await mounted.connection.transcriptWindowReads.count == 2)
    }
}
#endif
