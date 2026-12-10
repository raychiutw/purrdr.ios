import Foundation
import PurrdrCore
import Testing

/// 聊天列表定位(#1281、ADR-0014):事件序列進、一個目標出。不用時鐘,不靠重試額度。
@Suite("聊天列表定位")
struct ChatPositioningTests {
    static func row(_ id: String) -> ConversationRow {
        ConversationRow(id: id, entry: .item(.agentText(AgentText(id: id, markdown: id, date: nil))))
    }

    static func update(_ cause: ConversationTimeline.Cause, _ ids: [String] = ["r1"]) -> ConversationTimeline.Update {
        ConversationTimeline.Update(cause: cause, changes: ids.enumerated().map { .inserted(row($1), at: $0) })
    }

    /// 已有內容的定位(跳過開啟)。
    static func openedAtBottom() -> ChatPositioning {
        var positioning = ChatPositioning()
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        positioning.receive(.measured(distanceFromBottom: 0))
        return positioning
    }

    // MARK: - 開啟(#1281)

    @Test("沒有內容時沒有目標;第一次有內容就貼最底")
    func openingTargetsBottomOnceThereIsContent() {
        var positioning = ChatPositioning()
        #expect(positioning.isOpening)
        #expect(positioning.nextTarget(distanceFromBottom: 900) == nil)
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 900) == .bottom(animated: false))
    }

    @Test("快取先給、主機內容後給(上方多很多列)、列高重新量準:任何一刻離底變遠都還是貼底,意圖不變")
    func cacheThenHostThenRemeasureKeepsBottom() {
        var positioning = ChatPositioning()
        // 快取內容。
        positioning.receive(.timeline(Self.update(.refreshed, ["c1", "c2"])))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 600) == .bottom(animated: false))
        positioning.receive(.measured(distanceFromBottom: 0))
        // 主機內容接上:上方插入很多列。
        positioning.receive(.timeline(Self.update(.refreshed, ["h1", "h2", "h3"])))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        // 列高一輪一輪被量準,離底距離跳來跳去(含過期的負值),都不是使用者手勢。
        for distance in [1561.0, -300, 2660, 1788, 12, 0] {
            positioning.receive(.measured(distanceFromBottom: distance))
        }
        #expect(positioning.isPinnedToLatest)
        // 量準的過程裡還沒到底,就一直有目標,直到真的到底才收斂。
        #expect(positioning.nextTarget(distanceFromBottom: 1788) == .bottom(animated: false))
        #expect(positioning.nextTarget(distanceFromBottom: 40) == .bottom(animated: false))
        #expect(positioning.nextTarget(distanceFromBottom: 0.5) == nil)
        #expect(positioning.intent == .pinnedToLatest)
    }

    @Test("被擋下(拖曳、鍵盤動畫、選單、動畫捲動)時不輸出目標,放開後仍是貼底")
    func gatedTargetsComeBackAfterRelease() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.timeline(Self.update(.agentReply)))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))

        positioning.receive(.keyboardAnimation(isRunning: true))
        #expect(positioning.nextTarget(distanceFromBottom: 200) == nil)
        positioning.receive(.keyboardAnimation(isRunning: false))

        positioning.receive(.menu(isOpen: true))
        #expect(positioning.nextTarget(distanceFromBottom: 200) == nil)
        positioning.receive(.menu(isOpen: false))

        positioning.receive(.scrollAnimation(isRunning: true))
        #expect(positioning.nextTarget(distanceFromBottom: 200) == nil)
        positioning.receive(.scrollAnimation(isRunning: false))

        #expect(positioning.nextTarget(distanceFromBottom: 200) == .bottom(animated: false))
    }

    // MARK: - 意圖只由使用者手勢與明確動作改變

    @Test("排版與程式造成的位移不改意圖,只有使用者捲動能離開貼最新")
    func onlyUserScrollLeavesLatest() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.measured(distanceFromBottom: 900))
        #expect(positioning.isPinnedToLatest)

        positioning.receive(.userBeganDragging)
        let change = positioning.receive(.userScrolled(distanceFromBottom: 400))
        #expect(change == ChatPositioning.IntentChange(from: .pinnedToLatest, to: .reading(anchorRowID: nil), cause: .userScrolled))
        #expect(!positioning.isPinnedToLatest)
    }

    @Test("使用者捲回底部附近時恢復貼最新")
    func scrollingBackNearBottomPinsAgain() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 400))
        positioning.receive(.userEndedDragging(distanceFromBottom: 20))
        #expect(positioning.isPinnedToLatest)
        positioning.receive(.timeline(Self.update(.agentReply)))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 200) == .bottom(animated: false))
    }

    @Test("閱讀中,Agent 回覆不觸發捲動;排版量到離底很遠也不補貼底")
    func readingIsNotPulledAway() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 400))
        positioning.receive(.timeline(Self.update(.agentReply)))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        positioning.receive(.measured(distanceFromBottom: 900))
        #expect(positioning.nextTarget(distanceFromBottom: 900) == nil)
    }

    @Test("閱讀中套用內容:維持套用前的錨點列")
    func contentAppliedWhileReadingKeepsAnchor() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 300))
        positioning.receive(.timeline(Self.update(.agentReply)))
        positioning.receive(.contentApplied(anchorRowID: "r7", hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 300) == .keepVisible(rowID: "r7"))
        #expect(positioning.nextTarget(distanceFromBottom: 300) == nil)
    }

    @Test("往上補舊訊息:內容套用後才維持目前可見的列(套用前不處理)")
    func olderLoadedWaitsForContentToApply() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 300))
        positioning.receive(.firstVisibleRowChanged(id: "r5"))
        positioning.receive(.timeline(Self.update(.olderLoaded, ["r1", "r2"])))
        #expect(positioning.nextTarget(distanceFromBottom: 300) == nil, "內容還沒套用,待辦不能被提早消耗")
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 300) == .keepVisible(rowID: "r5"))
        #expect(!positioning.isPinnedToLatest)
    }

    @Test("閱讀中下拉重新整理:套用後維持原本可見的那一列,不跳到最新")
    func refreshedWhileReadingKeepsVisibleRow() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 300))
        positioning.receive(.firstVisibleRowChanged(id: "r5"))
        positioning.receive(.timeline(Self.update(.refreshed, ["r1", "r2"])))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 300) == .keepVisible(rowID: "r5"))
        #expect(positioning.nextTarget(distanceFromBottom: 300) == nil)
        #expect(!positioning.isPinnedToLatest)
    }

    @Test("貼最新時下拉重新整理:仍貼底,不另外維持位置")
    func refreshedWhilePinnedStaysAtBottom() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.firstVisibleRowChanged(id: "r5"))
        positioning.receive(.timeline(Self.update(.refreshed, ["r1"])))
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 200) == .bottom(animated: false))
    }

    // MARK: - 明確動作

    @Test("使用者送出:貼最新並貼底,不加動畫(#497)")
    func userSentPinsToBottomWithoutAnimation() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 400))
        let change = positioning.receive(.timeline(Self.update(.userSent)))
        #expect(change?.cause == .userSent)
        positioning.receive(.contentApplied(anchorRowID: nil, hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 400) == .bottom(animated: false))
        #expect(positioning.isPinnedToLatest)
    }

    @Test("跳到最新:動畫貼底只一次,之後的收斂不再動畫")
    func jumpToLatestAnimatesOnce() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 600))
        let change = positioning.receive(.jumpToLatest)
        #expect(change?.cause == .jumpToLatest)
        #expect(positioning.nextTarget(distanceFromBottom: 600) == .bottom(animated: true))
        #expect(positioning.nextTarget(distanceFromBottom: 30) == .bottom(animated: false))
        #expect(positioning.nextTarget(distanceFromBottom: 0) == nil)
    }

    @Test("上方 inset 改變且原本貼著頂端(閱讀中):對齊頂端;貼最新時由貼底涵蓋")
    func topInsetChangedPinsTopEdgeOnlyWhileReading() {
        var reading = Self.openedAtBottom()
        reading.receive(.userScrolled(distanceFromBottom: 400))
        reading.receive(.topInsetChanged(wasAtTopEdge: true))
        #expect(reading.nextTarget(distanceFromBottom: 400) == .topEdge)
        #expect(reading.nextTarget(distanceFromBottom: 400) == nil)

        var pinned = Self.openedAtBottom()
        pinned.receive(.topInsetChanged(wasAtTopEdge: true))
        #expect(pinned.nextTarget(distanceFromBottom: 0) == nil)
        pinned.receive(.topInsetChanged(wasAtTopEdge: true))
        #expect(pinned.nextTarget(distanceFromBottom: 50) == .bottom(animated: false))
        #expect(pinned.nextTarget(distanceFromBottom: 0) == nil)
    }

    @Test("維持位置之後不再貼頂:同一輪的貼頂待辦被維持位置取代,不會把畫面拉去頂端")
    func keepVisibleSupersedesTopEdgePin() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 400))
        positioning.receive(.topInsetChanged(wasAtTopEdge: true))
        positioning.receive(.timeline(Self.update(.agentReply)))
        positioning.receive(.contentApplied(anchorRowID: "r7", hasContent: true))
        #expect(positioning.nextTarget(distanceFromBottom: 400) == .keepVisible(rowID: "r7"))
        #expect(positioning.nextTarget(distanceFromBottom: 400) == nil)
    }

    @Test("拖曳中延後頂端對齊")
    func topEdgePinDefersWhileDragging() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.userScrolled(distanceFromBottom: 400))
        positioning.receive(.userBeganDragging)
        positioning.receive(.topInsetChanged(wasAtTopEdge: true))
        #expect(positioning.nextTarget(distanceFromBottom: 400) == nil)
    }

    @Test("列高、列表高度與鍵盤改變(貼最新)只要還沒在底部就有目標")
    func viewportChangesKeepPinnedBottom() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.viewportChanged)
        #expect(positioning.nextTarget(distanceFromBottom: 0) == nil)
        #expect(positioning.nextTarget(distanceFromBottom: 280) == .bottom(animated: false))
    }

    @Test("沒有變更的更新不改任何狀態")
    func emptyUpdateYieldsNothing() {
        var positioning = Self.openedAtBottom()
        positioning.receive(.timeline(.init(cause: .agentReply, changes: [])))
        #expect(positioning.nextTarget(distanceFromBottom: 0) == nil)
    }

    // MARK: - 位移補償與意圖是同一個來源

    @Test("位移補償依意圖:貼最新底部錨定,閱讀中只補頂緣上方的列")
    func compensationFollowsIntent() {
        var positioning = Self.openedAtBottom()
        let pinned = positioning.offsetAdjustment(
            rowMinY: 100, oldHeight: 60, newHeight: 460, visibleTop: 1000, contentHeight: 3000, visibleHeight: 700)
        #expect(pinned == 400)

        positioning.receive(.userScrolled(distanceFromBottom: 500))
        let reading = positioning.offsetAdjustment(
            rowMinY: 100, oldHeight: 60, newHeight: 460, visibleTop: 1000, contentHeight: 3000, visibleHeight: 700)
        #expect(reading == 400)
        let below = positioning.offsetAdjustment(
            rowMinY: 1500, oldHeight: 60, newHeight: 460, visibleTop: 1000, contentHeight: 3000, visibleHeight: 700)
        #expect(below == 0)
    }
}
