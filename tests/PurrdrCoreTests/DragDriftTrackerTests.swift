import Foundation
import PurrdrCore
import Testing

/// 手指拖曳中的閱讀位移(#765 驗收用除錯量測):正在讀的列在畫面上的移動要等於手指的移動。
@Suite("手指拖曳位移追蹤")
struct DragDriftTrackerTests {
    @Test("列跟著手指走,不算跳動")
    func rowFollowingFingerIsNotAJump() {
        var tracker = DragDriftTracker()
        tracker.observe(rowID: "r1", screenY: 300, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 340, fingerTranslation: 40, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 395.5, fingerTranslation: 95, isOverscrolled: false)
        #expect(tracker.jumpCount == 0)
    }

    @Test("手指沒動、列卻移動(上方的列量到實際高度沒補位移),算一次跳動")
    func rowMovingWithoutFingerIsAJump() {
        var tracker = DragDriftTracker()
        tracker.observe(rowID: "r1", screenY: 300, fingerTranslation: 10, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 480, fingerTranslation: 10, isOverscrolled: false)
        #expect(tracker.jumpCount == 1)
    }

    @Test("每次跳動只算一次:跳完以新位置為準")
    func eachJumpCountsOnce() {
        var tracker = DragDriftTracker()
        tracker.observe(rowID: "r1", screenY: 300, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 400, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 420, fingerTranslation: 20, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 380, fingerTranslation: 30, isOverscrolled: false)
        #expect(tracker.jumpCount == 2)
    }

    @Test("換了錨列(捲過去了)重新取基準,不算跳動")
    func newAnchorRowRebaselines() {
        var tracker = DragDriftTracker()
        tracker.observe(rowID: "r1", screenY: 100, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r0", screenY: 120, fingerTranslation: 60, isOverscrolled: false)
        tracker.observe(rowID: "r0", screenY: 150, fingerTranslation: 90, isOverscrolled: false)
        #expect(tracker.jumpCount == 0)
    }

    @Test("拉過頭(回彈)時列不跟手指等速,不量;放手後重新開始")
    func overscrollAndNewDragDoNotCount() {
        var tracker = DragDriftTracker()
        tracker.observe(rowID: "r1", screenY: 100, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 130, fingerTranslation: 60, isOverscrolled: true)
        tracker.observe(rowID: "r1", screenY: 140, fingerTranslation: 80, isOverscrolled: false)
        tracker.endDrag()
        tracker.observe(rowID: "r1", screenY: 500, fingerTranslation: 0, isOverscrolled: false)
        #expect(tracker.jumpCount == 0)
    }

    @Test("沒有錨列時不量;跳動次數跨拖曳累計")
    func countAccumulatesAcrossDrags() {
        var tracker = DragDriftTracker()
        tracker.observe(rowID: nil, screenY: 0, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 100, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 200, fingerTranslation: 0, isOverscrolled: false)
        tracker.endDrag()
        tracker.observe(rowID: "r1", screenY: 100, fingerTranslation: 0, isOverscrolled: false)
        tracker.observe(rowID: "r1", screenY: 50, fingerTranslation: 0, isOverscrolled: false)
        #expect(tracker.jumpCount == 2)
    }

    @Test("新觸控開始、拖曳手勢還沒辨識(手指位移是上一次的殘值)時不取樣")
    func doesNotSampleBeforeGestureRecognized() {
        #expect(!DragDriftTracker.shouldSample(isTracking: true, isGestureActive: false))
    }

    @Test("手勢進行中才取樣")
    func samplesWhileGestureActive() {
        #expect(DragDriftTracker.shouldSample(isTracking: true, isGestureActive: true))
    }

    @Test("沒有觸控(慣性捲動)不取樣")
    func doesNotSampleWithoutTouch() {
        #expect(!DragDriftTracker.shouldSample(isTracking: false, isGestureActive: true))
        #expect(!DragDriftTracker.shouldSample(isTracking: false, isGestureActive: false))
    }
}
