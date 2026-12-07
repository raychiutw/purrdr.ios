#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 聊天列表在「程式驅動的大幅跳動」下的自適應高度成本(0.51.x 實機卡頓記錄:大卡頓都在 scroll=idle、同時有大量 cell 自適應)。
/// 字級 XXXL、長 Markdown、程式碼區塊、表格:量自適應次數、位移補償次數與位移量、單步最長主執行緒阻塞。
@Suite(.serialized)
@MainActor
struct ChatSelfSizingTests {
    static let layoutTests = ConversationLayoutTests()
    static let category = UIContentSizeCategory.extraExtraExtraLarge

    static let table = """
        | 項目 | 狀態 | 說明 |
        | --- | --- | --- |
        | 匯出 | 完成 | 日期放在最前面,含逗號的備註加引號 |
        | 匯入 | 進行中 | 需要處理 BOM 與 CRLF 兩種換行 |
        | 測試 | 待辦 | 補上引號、換行與空值的案例 |
        """

    /// 長 Markdown、程式碼區塊、表格輪流出現的 Agent 回覆。
    static func heavyLines(_ count: Int, firstIndex: Int = 100) -> [String] {
        (0..<count).map { index in
            let text: String
            switch index % 4 {
            case 0: text = "第 \(index) 則:\n\n```swift\nlet value = \(index)\nfunc render() {\n    print(value)\n}\n```\n\n" + ConversationLayoutTests.longText
            case 1: text = "第 \(index) 則:\n\n" + table + "\n\n" + ConversationLayoutTests.longText
            case 2: text = "## 第 \(index) 則\n\n- 項目一\n- 項目二\n- 項目三\n\n" + ConversationLayoutTests.longText
            default: text = "第 \(index) 則:" + ConversationLayoutTests.longText
            }
            return ConversationLayoutTests.textLine(firstIndex + index, text)
        }
    }

    /// 以 `CADisplayLink` 量主執行緒更新間隔,取最長的一個(毫秒)與超過 33 ms 的次數。
    @MainActor
    final class GapMeter {
        private var link: CADisplayLink?
        private var last: CFTimeInterval?
        private(set) var longest = 0.0
        private(set) var over33 = 0

        func start() {
            longest = 0
            over33 = 0
            last = nil
            let target = Target(self)
            link = CADisplayLink(target: target, selector: #selector(Target.tick(_:)))
            link?.add(to: .main, forMode: .common)
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        fileprivate func tick(_ link: CADisplayLink) {
            if let last {
                let gap = (link.timestamp - last) * 1000
                longest = max(longest, gap)
                if gap > 33 { over33 += 1 }
            }
            last = link.timestamp
        }

        @MainActor
        private final class Target: NSObject {
            weak var meter: GapMeter?
            init(_ meter: GapMeter) { self.meter = meter }
            @objc func tick(_ link: CADisplayLink) { meter?.tick(link) }
        }
    }

    struct Result: CustomStringConvertible {
        var counts: ChatListSizingProbe.Counts
        var longestGap: Double
        var over33: Int
        var description: String {
            "fits=\(counts.fits) heightChanges=\(counts.heightChanges) fitMs=\(Int(counts.fitMilliseconds)) longestFitMs=\(String(format: "%.1f", counts.longestFitMilliseconds)) "
                + "layoutAdj=\(counts.layoutAdjustments) layoutAdjPts=\(Int(counts.layoutAdjustmentPoints)) "
                + "progOffsets=\(counts.programmaticOffsets) progPts=\(Int(counts.programmaticOffsetPoints)) cacheHits=\(counts.cacheHits) "
                + "longestGapMs=\(Int(longestGap)) over33=\(over33)"
        }
    }

    struct Rig {
        var mounted: ConversationLayoutTests.Mounted
        let scroll: UICollectionView
        let controller: ChatListViewController
    }

    func rig(lines: [String], paged: Bool = false, category: UIContentSizeCategory = ChatSelfSizingTests.category) async throws -> Rig {
        let mounted = try await Self.layoutTests.open(window: lines, contentSizeCategory: category, sceneActive: true, paged: paged)
        try await Self.layoutTests.waitForFollow(mounted)
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
        return Rig(mounted: mounted, scroll: scroll, controller: controller)
    }

    /// 等排版靜下來:連續幾輪 contentSize 與 offset 都沒變。
    func settle(_ rig: Rig, maxSeconds: Double = 6) async throws {
        var stable = 0
        var last = (rig.scroll.contentSize.height, rig.scroll.contentOffset.y)
        let deadline = ContinuousClock.now + .seconds(maxSeconds)
        while stable < 8, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            rig.mounted.window.layoutIfNeeded()
            let now = (rig.scroll.contentSize.height, rig.scroll.contentOffset.y)
            stable = now == last ? stable + 1 : 0
            last = now
        }
    }

    /// 模擬讀者用手指把列表拉到某個位置:照 UIScrollView 委派的順序呼叫(開始拖曳、結束拖曳),
    /// 位移本身在沒有委派的情況下設定(測試裡 `isDragging` 不會是 true,`scrollViewDidScroll` 會被當成程式捲動)。
    func scrollAsReader(_ rig: Rig, toY y: CGFloat) async throws {
        rig.controller.scrollViewWillBeginDragging(rig.scroll)
        let delegate = rig.scroll.delegate
        rig.scroll.delegate = nil
        rig.scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        rig.mounted.window.layoutIfNeeded()
        rig.scroll.delegate = delegate
        rig.controller.scrollViewDidEndDragging(rig.scroll, willDecelerate: false)
        try await settle(rig)
    }

    func measure(_ rig: Rig, _ body: () async throws -> Void) async throws -> Result {
        let meter = GapMeter()
        rig.controller.sizingProbe.reset()
        meter.start()
        try await body()
        try await settle(rig)
        meter.stop()
        return Result(counts: rig.controller.sizingProbe.counts, longestGap: meter.longest, over33: meter.over33)
    }

    static func distanceFromBottom(_ scroll: UIScrollView) -> Int {
        Int(scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom - scroll.contentOffset.y)
    }

    // MARK: - 場景

    @Test("開啟長對話(XXXL):停在最底之前的自適應與位移補償")
    func opening() async throws {
        let mounted = try await Self.layoutTests.open(
            window: ConversationLayoutTests.lines + Self.heavyLines(100), contentSizeCategory: Self.category, sceneActive: true, paged: true)
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        let meter = GapMeter()
        meter.start()
        try await Self.layoutTests.waitForFollow(mounted)
        let scroll = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: scroll))
        let rig = Rig(mounted: mounted, scroll: scroll, controller: controller)
        try await settle(rig)
        meter.stop()
        let result = Result(counts: controller.sizingProbe.counts, longestGap: meter.longest, over33: meter.over33)
        print("SIZING opening \(result) distanceFromBottom=\(Self.distanceFromBottom(scroll)) following=\(controller.isFollowingLatest) contentHeight=\(Int(scroll.contentSize.height))")
        // 修前 3311pt(列高在停下之後才量準、內容變高,位移沒人補);修後停在最底。
        #expect(Self.distanceFromBottom(scroll) <= 1, "開啟後離最底還有 \(Self.distanceFromBottom(scroll))pt")
    }

    @Test("長對話(XXXL):由頂端按「跳到最新」")
    func jumpToLatestFromTop() async throws {
        let rig = try await rig(lines: ConversationLayoutTests.lines + Self.heavyLines(100), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await settle(rig)
        // 先到頂端(讀者往上翻到很前面),再等排版靜下來。
        try await scrollAsReader(rig, toY: -rig.scroll.adjustedContentInset.top)
        print("SIZING readerAt offsetY=\(Int(rig.scroll.contentOffset.y)) distance=\(Self.distanceFromBottom(rig.scroll)) following=\(rig.controller.isFollowingLatest)")
        try #require(!rig.controller.isFollowingLatest, "讀者往上翻之後不該還在跟隨最新")
        let result = try await measure(rig) {
            rig.controller.jumpToLatest()
        }
        print("SIZING jumpToLatest \(result) distanceFromBottom=\(Self.distanceFromBottom(rig.scroll)) following=\(rig.controller.isFollowingLatest) contentHeight=\(Int(rig.scroll.contentSize.height))")
        // 修前:動畫跨過整段沒量過的列,停在離最底 8196pt。修後直接跳、對準最底。
        #expect(Self.distanceFromBottom(rig.scroll) <= 1, "跳到最新後離最底還有 \(Self.distanceFromBottom(rig.scroll))pt")
        #expect(result.counts.fits <= 10, "跳到最新自適應 \(result.counts.fits) 次(修前動畫途中逐列自適應)")
    }

    @Test("長對話(XXXL):跟隨最新時連續追加 Agent 回覆")
    func followingAppends() async throws {
        let rig = try await rig(lines: ConversationLayoutTests.lines + Self.heavyLines(100), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await settle(rig)
        let extra = Self.heavyLines(20, firstIndex: 500)
        var mounted = rig.mounted
        let result = try await measure(rig) {
            for line in extra {
                await Self.layoutTests.push(line, to: &mounted)
                try await chatListPause(.milliseconds(120))
            }
        }
        print("SIZING followingAppends(20) \(result) distanceFromBottom=\(Self.distanceFromBottom(rig.scroll)) following=\(rig.controller.isFollowingLatest)")
        // 修前:fits 223、列高改變 161(每次追加都把已量過的列重新量一遍)、停在離最底 1264pt。
        #expect(result.counts.heightChanges <= 60, "列高改變 \(result.counts.heightChanges) 次")
        #expect(result.counts.fits <= 130, "自適應 \(result.counts.fits) 次")
        #expect(Self.distanceFromBottom(rig.scroll) <= 1, "追加後離最底還有 \(Self.distanceFromBottom(rig.scroll))pt")
    }

    @Test("長對話(XXXL):一次湊進 20 則(重連後補上、App 回前景)")
    func burstAppend() async throws {
        let rig = try await rig(lines: ConversationLayoutTests.lines + Self.heavyLines(100), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await settle(rig)
        let extra = Self.heavyLines(20, firstIndex: 500)
        var mounted = rig.mounted
        let result = try await measure(rig) {
            for line in extra { await Self.layoutTests.push(line, to: &mounted) }
        }
        print("SIZING burstAppend(20) \(result) distanceFromBottom=\(Self.distanceFromBottom(rig.scroll)) following=\(rig.controller.isFollowingLatest)")
        // 修前:fits 54、列高改變 35、停在離最底 1179pt。
        #expect(result.counts.heightChanges <= 20, "列高改變 \(result.counts.heightChanges) 次")
        #expect(Self.distanceFromBottom(rig.scroll) <= 1, "一次湊進後離最底還有 \(Self.distanceFromBottom(rig.scroll))pt")
    }

    @Test("閱讀中一次接上很多內容:交給捲動決策者的離底距離是落定後的值,「跳到最新」不消失")
    func readingBurstKeepsMeasuredDistanceFresh() async throws {
        let rig = try await rig(lines: ConversationLayoutTests.lines + Self.heavyLines(100), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await settle(rig)
        try await scrollAsReader(rig, toY: rig.scroll.contentOffset.y - 1300)
        try #require(!rig.controller.isFollowingLatest)
        var mounted = rig.mounted
        let before = rig.scroll.contentSize.height
        for line in Self.heavyLines(20, firstIndex: 500) { await Self.layoutTests.push(line, to: &mounted) }
        try await settle(rig)
        let actual = Double(Self.distanceFromBottom(rig.scroll))
        let measured = rig.controller.measuredDistanceFromBottomForTesting
        print("SIZING readingBurst before=\(Int(before)) after=\(Int(rig.scroll.contentSize.height)) actual=\(Int(actual)) measured=\(Int(measured))")
        #expect(abs(measured - actual) <= 1, "決策者的離底距離 \(measured),實際 \(actual)")
    }

    @Test("超過一個讀取視窗的長對話(XXXL):往上補讀舊頁併入")
    func loadingOlderPage() async throws {
        let rig = try await rig(lines: ConversationLayoutTests.lines + Self.heavyLines(400), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await settle(rig)
        try await scrollAsReader(rig, toY: -rig.scroll.adjustedContentInset.top)
        let result = try await measure(rig) {
            await rig.mounted.model.loadOlder()
        }
        print("SIZING loadOlder \(result) contentHeight=\(Int(rig.scroll.contentSize.height)) older=\(rig.mounted.model.older)")
        // 修前:fits 96、列高改變 59。
        #expect(result.counts.heightChanges <= 35, "列高改變 \(result.counts.heightChanges) 次")
    }

    /// 往上補讀舊頁:原本看的那一列在畫面上的位置不該動(#923)。
    private func olderPageDrift(startFraction: Double, category: UIContentSizeCategory = ChatSelfSizingTests.category) async throws -> (drift: Double, result: Result, anchor: String) {
        let rig = try await rig(lines: ConversationLayoutTests.lines + Self.heavyLines(400), paged: true, category: category)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await settle(rig)
        let top = -rig.scroll.adjustedContentInset.top
        // 讀者停在離頂端不遠處(startFraction 個畫面高),然後補讀舊頁。
        try await scrollAsReader(rig, toY: top + max(startFraction, 2) * rig.scroll.bounds.height)
        if startFraction < 1 {
            // 讀者已翻到最頂端、看得到「更早」列:不經委派移到頂端(委派會自動觸發補讀),再由測試補讀。
            let delegate = rig.scroll.delegate
            rig.scroll.delegate = nil
            rig.scroll.setContentOffset(CGPoint(x: 0, y: top), animated: false)
            rig.mounted.window.layoutIfNeeded()
            rig.scroll.delegate = delegate
            try await Task.sleep(for: .milliseconds(200))
        } else if startFraction < 2 {
            try await scrollAsReader(rig, toY: top + startFraction * rig.scroll.bounds.height)
        }
        print("SIZING olderPre start=\(startFraction) older=\(rig.mounted.model.older) rows=\(rig.scroll.numberOfItems(inSection: 0)) offset=\(Int(rig.scroll.contentOffset.y)) visible=\(rig.scroll.indexPathsForVisibleItems.map(\.item).sorted()) olderY=\(rig.controller.screenY(ofRow: "older").map { Int($0) } ?? -1)")
        let before = try #require(rig.controller.readingAnchorForTesting)
        print("SIZING olderBefore start=\(startFraction) anchor=\(before.id) y=\(Int(before.screenY)) older=\(rig.mounted.model.older) rows=\(rig.scroll.numberOfItems(inSection: 0)) offset=\(Int(rig.scroll.contentOffset.y))")
        var series: [Int] = []
        var olderSeries: [Int] = []
        print("SIZING olderRowY before=\(Int(rig.controller.screenY(ofRow: "older") ?? -999_999))")
        let result = try await measure(rig) {
            await rig.mounted.model.loadOlder()
            for _ in 0..<12 {
                series.append(Int(rig.controller.screenY(ofRow: before.id) ?? -999_999))
                olderSeries.append(Int(rig.controller.screenY(ofRow: "older") ?? -999_999))
                try await chatListPause(.milliseconds(100))
            }
        }
        print("SIZING olderSeries \(series) olderRow=\(olderSeries) rowsAfter=\(rig.scroll.numberOfItems(inSection: 0))")
        let after = try #require(rig.controller.screenY(ofRow: before.id), "錨點列在補讀後消失")
        let drift = after - before.screenY
        let probeCounts = rig.controller.sizingProbe.counts
        print("SIZING [DEBUG-1097] counts remeasure=\(probeCounts.remeasureInvalidations) restores=\(probeCounts.restores) skipped=\(probeCounts.skippedRestores) applies=\(probeCounts.applies)")
        for line in rig.controller.sizingProbe.trace { print("SIZING [DEBUG-1097] trace \(line)") }
        print("SIZING olderDrift start=\(startFraction) anchor=\(before.id) before=\(Int(before.screenY)) after=\(Int(after)) drift=\(Int(drift)) older=\(rig.mounted.model.older) \(result)")
        return (drift, result, before.id)
    }

    @Test("往上補讀釘住閱讀錨後搜尋命中捲到某列:程式化捲動釋放釘住的錨(#923)")
    func programmaticScrollReleasesPinnedAnchor() async throws {
        let rig = try await rig(lines: ConversationLayoutTests.lines + Self.heavyLines(400), paged: true)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await settle(rig)
        let top = -rig.scroll.adjustedContentInset.top
        try await scrollAsReader(rig, toY: top + 2 * rig.scroll.bounds.height)
        await rig.mounted.model.loadOlder()
        try await chatListPause(.milliseconds(300))
        #expect(rig.controller.pinnedAnchorForTesting != nil, "補讀舊頁後應釘住閱讀錨(前提)")

        // 搜尋命中不是跟隨最新,套用內容時不會靠「候選為 nil」清掉釘住的錨,只有 perform 的接線能釋放它。
        // 釋放後的內容套用會用新的畫面位置重新釘住,所以輪詢「曾經是 nil」,不看最終值。
        let target = try #require(rig.mounted.model.items.dropLast(3).last?.id)
        rig.controller.reveal(rowID: target)
        var wasReleased = false
        for _ in 0..<100 {
            if rig.controller.pinnedAnchorForTesting == nil { wasReleased = true; break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(wasReleased, "程式化捲動後釘住的錨沒有釋放")
    }

    @Test("往上補讀舊頁(XXXL):停在頂端時錨點列位移為 0")
    func olderPageKeepsAnchorAtTop() async throws {
        let r = try await olderPageDrift(startFraction: 0)
        #expect(abs(r.drift) <= 1, "錨點列位移 \(r.drift)pt")
    }

    @Test("往上補讀舊頁(XXXL):離頂端一個畫面時錨點列位移為 0")
    func olderPageKeepsAnchorNearTop() async throws {
        let r = try await olderPageDrift(startFraction: 1)
        #expect(abs(r.drift) <= 1, "錨點列位移 \(r.drift)pt")
    }

    @Test("往上補讀舊頁(XXXL):離頂端兩個畫面時錨點列位移為 0")
    func olderPageKeepsAnchorTwoScreens() async throws {
        let r = try await olderPageDrift(startFraction: 2)
        #expect(abs(r.drift) <= 1, "錨點列位移 \(r.drift)pt")
    }

    @Test("往上補讀舊頁(預設字級):離頂端一個畫面與最頂端的錨點列位移都為 0")
    func olderPageKeepsAnchorAtDefaultSize() async throws {
        for fraction in [0.0, 1.0] {
            let r = try await olderPageDrift(startFraction: fraction, category: .large)
            #expect(abs(r.drift) <= 1, "預設字級 start=\(fraction) 錨點列位移 \(r.drift)pt")
        }
    }

    // MARK: - 進入聊天直接落在最新底部(#942)

    /// 開啟一個「有快取」的長對話,逐 2 ms 取樣:列表第一次有列的那個畫面,離最底多遠;之後各階段的離底距離。
    struct OpenSamples {
        var firstVisibleDistance: Int?
        var firstVisibleOffset: Int?
        var worstAfterFirst = 0
    }

    func openWithCache(
        category: UIContentSizeCategory, hostDelaysPastTimeout: Bool
    ) async throws -> (rig: Rig, samples: OpenSamples, afterCache: Int?) {
        let all = ConversationLayoutTests.lines + Self.heavyLines(100)
        let cachedLines = Array(all.dropLast(6))
        let cache = InMemoryConversationCache()
        await cache.save(
            CachedConversation(
                sessionID: ConversationLayoutTests.sessionID, messages: cachedLines.flatMap(HostSideClaudeTranscript.messages(in:)),
                metadata: TranscriptMetadata(), path: ConversationLayoutTests.path, cursor: ConversationLayoutTests.bytes(cachedLines), windowStart: 0),
            chatKey: ConversationLayoutTests.paneID)
        let mounted = try await Self.layoutTests.open(
            window: all, contentSizeCategory: category, sceneActive: true, paged: true, cache: cache, holdsTranscripts: hostDelaysPastTimeout)
        var samples = OpenSamples()
        var afterCache: Int?
        var scroll: UICollectionView?
        var controller: ChatListViewController?
        var released = false
        let deadline = ContinuousClock.now + .seconds(hostDelaysPastTimeout ? 4 : 3)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
            if scroll == nil { scroll = ConversationLayoutTests.findCollectionView(mounted.window) }
            guard let list = scroll, list.numberOfItems(inSection: 0) > 0 else { continue }
            let distance = Self.distanceFromBottom(list)
            if samples.firstVisibleDistance == nil {
                samples.firstVisibleDistance = distance
                samples.firstVisibleOffset = Int(list.contentOffset.y)
                if hostDelaysPastTimeout {
                    // 主機還沒回(逾時用快取):等快取畫面穩定、量一次,再放行主機。
                    try await Task.sleep(for: .milliseconds(600))
                    mounted.window.layoutIfNeeded()
                    afterCache = Self.distanceFromBottom(list)
                    await mounted.connection.releaseTranscripts()
                    released = true
                    controller = DiagnosticRecorderIOSTests.controller(of: list)
                    _ = controller
                    continue
                }
            } else {
                samples.worstAfterFirst = max(samples.worstAfterFirst, abs(distance))
            }
            if !hostDelaysPastTimeout || released, ContinuousClock.now > deadline - .seconds(1) { break }
        }
        let list = try #require(scroll, "列表一直沒有內容")
        let ctl = try #require(DiagnosticRecorderIOSTests.controller(of: list))
        let rig = Rig(mounted: mounted, scroll: list, controller: ctl)
        try await settle(rig)
        return (rig, samples, afterCache)
    }

    @Test("開啟有快取的長對話(XXXL):第一個可見畫面就在最底,之後不再補位")
    func openingWithCacheLandsAtBottom() async throws {
        let r = try await openWithCache(category: Self.category, hostDelaysPastTimeout: false)
        defer { r.rig.mounted.chat.cancel(); r.rig.mounted.window.isHidden = true }
        print("SIZING openWithCache first=\(r.samples.firstVisibleDistance ?? -1) offset=\(r.samples.firstVisibleOffset ?? -1) worstAfter=\(r.samples.worstAfterFirst) final=\(Self.distanceFromBottom(r.rig.scroll))")
        #expect(abs(r.samples.firstVisibleDistance ?? 9999) <= 1, "第一個可見畫面離最底 \(r.samples.firstVisibleDistance ?? -1)pt")
        #expect(r.samples.worstAfterFirst <= 1, "之後最多離最底 \(r.samples.worstAfterFirst)pt")
        #expect(Self.distanceFromBottom(r.rig.scroll) <= 1)
    }

    @Test("開啟有快取的長對話(預設字級):第一個可見畫面就在最底")
    func openingWithCacheLandsAtBottomDefaultSize() async throws {
        let r = try await openWithCache(category: .large, hostDelaysPastTimeout: false)
        defer { r.rig.mounted.chat.cancel(); r.rig.mounted.window.isHidden = true }
        print("SIZING openWithCache(large) first=\(r.samples.firstVisibleDistance ?? -1) worstAfter=\(r.samples.worstAfterFirst)")
        #expect(abs(r.samples.firstVisibleDistance ?? 9999) <= 1, "第一個可見畫面離最底 \(r.samples.firstVisibleDistance ?? -1)pt")
        #expect(r.samples.worstAfterFirst <= 1)
    }

    @Test("開啟有快取、主機逾時(XXXL):快取畫面貼底,主機內容回來後仍在最底")
    func openingWithCacheThenHostLandsAtBottom() async throws {
        let r = try await openWithCache(category: Self.category, hostDelaysPastTimeout: true)
        defer { r.rig.mounted.chat.cancel(); r.rig.mounted.window.isHidden = true }
        print("SIZING openWithCacheTimedOut first=\(r.samples.firstVisibleDistance ?? -1) afterCache=\(r.afterCache ?? -1) worstAfter=\(r.samples.worstAfterFirst) final=\(Self.distanceFromBottom(r.rig.scroll))")
        #expect(abs(r.samples.firstVisibleDistance ?? 9999) <= 1, "第一個可見畫面離最底 \(r.samples.firstVisibleDistance ?? -1)pt")
        #expect(abs(r.afterCache ?? 9999) <= 1, "快取畫面穩定後離最底 \(r.afterCache ?? -1)pt")
        #expect(Self.distanceFromBottom(r.rig.scroll) <= 1, "主機內容回來後離最底 \(Self.distanceFromBottom(r.rig.scroll))pt")
    }
}
#endif
