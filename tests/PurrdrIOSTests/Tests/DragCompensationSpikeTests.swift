#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 原型(spike):不經 app 的 ChatListLayout,用最小的 flow layout 量「畫面外上方的列變高時,各種補位移做法會不會被夾住」。
/// 輸出前綴 `SPIKE`;結論寫在 docs/research/chat-list-drag-compensation.md。
@MainActor
final class SpikeHost: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var heights: [CGFloat]
    init(heights: [CGFloat]) { self.heights = heights }
    func collectionView(_ cv: UICollectionView, numberOfItemsInSection section: Int) -> Int { heights.count }
    func collectionView(_ cv: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        cv.dequeueReusableCell(withReuseIdentifier: "c", for: indexPath)
    }
    func collectionView(_ cv: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: cv.bounds.width, height: heights[indexPath.item])
    }
}

final class SpikeLayout: UICollectionViewFlowLayout {
    var targetShift: CGFloat = 0
    var targetCalls = 0
    override func targetContentOffset(forProposedContentOffset proposed: CGPoint) -> CGPoint {
        targetCalls += 1
        return CGPoint(x: proposed.x, y: proposed.y + targetShift)
    }
}

@Suite(.serialized)
@MainActor
struct DragCompensationSpikeTests {
    enum Mode: String, CaseIterable {
        case none, offsetOnly, offsetAndSize, sizeThenOffsetTwoPass, targetOffset, directSetAfter
    }

    struct Result { var readerDelta: CGFloat; var offset: CGFloat; var expectedOffset: CGFloat; var contentGrowth: CGFloat; var directSets: Int }

    func run(_ mode: Mode, readerItem: Int = 20, growFrom: Int = 5, growTo: Int = 19, newHeight: CGFloat = 200) throws -> Result {
        let host = SpikeHost(heights: Array(repeating: 60, count: 40))
        let layout = SpikeLayout()
        layout.minimumLineSpacing = 12
        let cv = UICollectionView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), collectionViewLayout: layout)
        cv.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "c")
        cv.dataSource = host
        cv.delegate = host
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let vc = UIViewController()
        vc.view.addSubview(cv)
        window.rootViewController = vc
        window.makeKeyAndVisible()
        cv.reloadData()
        cv.layoutIfNeeded()
        let y0 = try #require(layout.layoutAttributesForItem(at: IndexPath(item: readerItem, section: 0))).frame.minY
        cv.contentOffset = CGPoint(x: 0, y: y0 - 100)
        cv.layoutIfNeeded()
        func readerScreenY() -> CGFloat {
            layout.layoutAttributesForItem(at: IndexPath(item: readerItem, section: 0))!.frame.minY - cv.contentOffset.y
        }
        let before = readerScreenY()
        let sizeBefore = cv.contentSize.height
        let shift = CGFloat(growTo - growFrom + 1) * (newHeight - 60)
        let startOffset = cv.contentOffset.y
        for i in growFrom...growTo { host.heights[i] = newHeight }
        let context = UICollectionViewFlowLayoutInvalidationContext()
        context.invalidateFlowLayoutDelegateMetrics = true
        context.invalidateFlowLayoutAttributes = true
        var directSets = 0
        switch mode {
        case .none: break
        case .offsetOnly: context.contentOffsetAdjustment.y = shift
        case .offsetAndSize:
            context.contentSizeAdjustment.height = shift
            context.contentOffsetAdjustment.y = shift
        case .sizeThenOffsetTwoPass:
            context.contentSizeAdjustment.height = shift
        case .targetOffset: layout.targetShift = shift
        case .directSetAfter: break
        }
        layout.invalidateLayout(with: context)
        if mode == .sizeThenOffsetTwoPass {
            cv.layoutIfNeeded()
            let second = UICollectionViewFlowLayoutInvalidationContext()
            second.contentOffsetAdjustment.y = shift
            layout.invalidateLayout(with: second)
        }
        cv.layoutIfNeeded()
        if mode == .directSetAfter {
            let moved = readerScreenY() - before
            cv.contentOffset.y += moved
            directSets += 1
            cv.layoutIfNeeded()
        }
        let result = Result(
            readerDelta: readerScreenY() - before, offset: cv.contentOffset.y, expectedOffset: startOffset + shift,
            contentGrowth: cv.contentSize.height - sizeBefore, directSets: directSets)
        window.isHidden = true
        return result
    }

    @Test("各補位移做法:畫面外上方 15 列由 60 變 200(非拖動,量夾住行為)", arguments: Mode.allCases)
    func clampMatrix(_ mode: Mode) throws {
        let r = try run(mode)
        print("SPIKE clamp mode=\(mode.rawValue) readerDelta=\(r.readerDelta) offset=\(r.offset) expected=\(r.expectedOffset) contentGrowth=\(r.contentGrowth)")
        #expect(r.contentGrowth == 2100)
        switch mode {
        case .none, .targetOffset:
            // 不補:讀者列被推下去整個增量;`targetContentOffset(forProposedContentOffset:)` 在失效排版時不會被呼叫(位移沒被採用)。
            #expect(r.readerDelta == 2100)
        case .offsetOnly, .offsetAndSize, .sizeThenOffsetTwoPass, .directSetAfter:
            // 沒有被夾在舊的可捲範圍內:位移補滿,讀者列不動。
            #expect(r.readerDelta == 0)
            #expect(r.offset == r.expectedOffset)
        }
    }
}

/// 候選 3(預先量測)的成本:開啟 36 列長對話,量全部列自適應一遍要幾次、多少毫秒(只印數字,不斷言耗時)。
@Suite(.serialized)
@MainActor
struct PreMeasureCostSpikeTests {
    @Test("預先量測成本:36 列 XXXL 自適應次數與毫秒")
    func costOfMeasuringEveryRow() async throws {
        let helper = ChatListInPlaceGrowthTests()
        let harness = try await helper.makeHarness(category: ChatListInPlaceGrowthTests.xxxl)
        defer { harness.window.isHidden = true }
        harness.controller.sizingProbe.reset()
        harness.controller.update(content: ChatListInPlaceGrowthTests.content(turns: 12, streamLines: nil))
        try await helper.settle(harness)
        let c = harness.controller.sizingProbe.counts
        let rows = harness.scroll.numberOfItems(inSection: 0)
        let line = "SPIKE premeasure rows=\(rows) fits=\(c.fits) fitMs=\(c.fitMilliseconds) longestMs=\(c.longestFitMilliseconds) heightChanges=\(c.heightChanges) contentH=\(harness.scroll.contentSize.height)"
        print(line)
        FileManager.default.createFile(atPath: "/tmp/spike-premeasure.txt", contents: Data(line.utf8))
    }
}

#endif
