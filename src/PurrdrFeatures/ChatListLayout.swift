#if os(iOS)
import PurrdrCore
import UIKit

/// 聊天列表的定位狀態(#1281):控制器與 layout 共用同一份,位移補償與捲動目標問的是同一個意圖,不再各持一份複本。
@MainActor
final class ChatPositioningBox {
    var value = ChatPositioning()
}

/// 聊天列表自適應高度與位移補償的累計數字(診斷與測試用;只加數字,不做 I/O)。
@MainActor
final class ChatListSizingProbe {
    struct Counts: Equatable {
        /// 列自適應(`preferredLayoutAttributesFitting`)的次數與總毫秒、單次最長毫秒。
        var fits = 0
        var fitMilliseconds = 0.0
        var longestFitMilliseconds = 0.0
        /// 自適應結果與原本(估計)高度不同的次數:每一次都會讓 layout 重算並補償位移。
        var heightChanges = 0
        /// layout 在列高改變時補的 contentOffset:次數與位移絕對值總和。
        var layoutAdjustments = 0
        var layoutAdjustmentPoints = 0.0
        /// 程式設定的 contentOffset(捲到底、錨點還原):次數與位移絕對值總和。
        var programmaticOffsets = 0
        var programmaticOffsetPoints = 0.0
        /// 自適應直接用了已知高度(沒有量)的次數。
        var cacheHits = 0
        /// layout 在重排後直接設 contentOffset 的次數(手指拖動、慣性中不得有)。
        var directOffsetSets = 0
    }

    private(set) var counts = Counts()

    func reset() { counts = Counts() }

    func noteFit(milliseconds: Double, heightChanged: Bool) {
        counts.fits += 1
        counts.fitMilliseconds += milliseconds
        counts.longestFitMilliseconds = max(counts.longestFitMilliseconds, milliseconds)
        if heightChanged { counts.heightChanges += 1 }
    }

    func noteCacheHit() { counts.cacheHits += 1 }

    func noteDirectOffsetSet() { counts.directOffsetSets += 1 }

    func noteLayoutAdjustment(points: Double) {
        counts.layoutAdjustments += 1
        counts.layoutAdjustmentPoints += abs(points)
    }

    func noteProgrammaticOffset(points: Double) {
        counts.programmaticOffsets += 1
        counts.programmaticOffsetPoints += abs(points)
    }
}

/// 聊天列表的單欄 layout(ADR-0014):全寬自適應高度的列，內容比畫面矮時貼著底部。
/// 列高在量到實際高度(preferred attributes)的同一次排版內補 contentOffset,位移的算法在 `ChatListLayoutMath`。
final class ChatListLayout: UICollectionViewFlowLayout {
    /// 位移補償問的意圖來源(與控制器的定位是同一份,#1281):貼最新時任何一列變高都保持底部不動;閱讀中只補頂緣在可見頂端上方的列(#765)。
    var positioning: ChatPositioningBox?
    var probe: ChatListSizingProbe?

    override init() {
        super.init()
        scrollDirection = .vertical
        minimumLineSpacing = 12
        minimumInteritemSpacing = 0
        sectionInset = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        estimatedItemSize = CGSize(width: 1, height: 60)
    }

    required init?(coder: NSCoder) {
        fatalError("ChatListLayout 只用程式碼建立")
    }

    /// 列的估計寬度要等於實際寬度,自適應才只改高度。
    func updateWidth(_ width: CGFloat) {
        let size = CGSize(width: max(1, width - sectionInset.left - sectionInset.right), height: 60)
        if estimatedItemSize != size { estimatedItemSize = size }
    }

    // MARK: - 底部錨定

    private var visibleHeight: CGFloat {
        guard let collectionView else { return 0 }
        let inset = collectionView.adjustedContentInset
        return collectionView.bounds.height - inset.top - inset.bottom
    }

    /// 貼底位移只在重排(`prepare`)時決定,重排之間固定:位移是排好的 layout 的一部分,UIKit 只在重排後才重新問 attributes。
    /// 若每次被問到都用「當下」的內容高度與可見高度重算,內容高度在批次更新中短暫偏小(實測 316pt)時,
    /// 整份 cell 被推下去 250pt、UIKit 套用了;之後位移算回 0,卻沒有人通知重排,cell 就一直停在錯的位置
    /// (`testAgentFiles` 間歇紅:可見 cell 比 layout 多 +249.67pt,最後一列捲不進輸入列上方)。
    private var bottomShift: CGFloat = 0

    override func prepare() {
        super.prepare()
        bottomShift = CGFloat(ChatListLayoutMath.bottomAnchorShift(contentHeight: super.collectionViewContentSize.height, visibleHeight: visibleHeight))
    }

    override var collectionViewContentSize: CGSize {
        var size = super.collectionViewContentSize
        size.height += bottomShift
        return size
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        let shift = bottomShift
        return super.layoutAttributesForElements(in: rect.offsetBy(dx: 0, dy: -shift))?.compactMap { Self.shifted($0, by: shift) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        super.layoutAttributesForItem(at: indexPath).flatMap { Self.shifted($0, by: bottomShift) }
    }

    private static func shifted(_ attributes: UICollectionViewLayoutAttributes, by shift: CGFloat) -> UICollectionViewLayoutAttributes? {
        guard shift != 0 else { return attributes }
        guard let copy = attributes.copy() as? UICollectionViewLayoutAttributes else { return attributes }
        copy.frame = attributes.frame.offsetBy(dx: 0, dy: shift)
        return copy
    }

    // MARK: - 列高改變時同一次排版補位置

    override func shouldInvalidateLayout(
        forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
        withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes
    ) -> Bool {
        let systemDecision = super.shouldInvalidateLayout(forPreferredLayoutAttributes: preferredAttributes, withOriginalAttributes: originalAttributes)
        guard let positioning else { return systemDecision }
        return positioning.value.invalidatesForSelfSizing(
            oldHeight: Double(originalAttributes.frame.height), newHeight: Double(preferredAttributes.frame.height),
            systemDecision: systemDecision, contentIsShorterThanVisible: bottomShift > 0)
    }

    override func invalidationContext(
        forPreferredLayoutAttributes preferredAttributes: UICollectionViewLayoutAttributes,
        withOriginalAttributes originalAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forPreferredLayoutAttributes: preferredAttributes, withOriginalAttributes: originalAttributes)
        guard let collectionView, let positioning, preferredAttributes.indexPath.item >= 0 else { return context }
        let adjustment = positioning.value.offsetAdjustment(
            rowMinY: originalAttributes.frame.minY,
            oldHeight: originalAttributes.frame.height,
            newHeight: preferredAttributes.frame.height,
            visibleTop: collectionView.contentOffset.y + collectionView.adjustedContentInset.top,
            contentHeight: super.collectionViewContentSize.height,
            visibleHeight: visibleHeight)
        if adjustment != 0 {
            probe?.noteLayoutAdjustment(points: adjustment)
            context.contentOffsetAdjustment.y += CGFloat(adjustment)
        }
        return context
    }

    // MARK: - 量到真實高度後的重排

    /// 閱讀錨能不能用這一列(列的 index;控制器依列 id 判斷:固定列、工作中指示不能當錨)。沒設就都可以。
    var isAnchorableItem: ((Int) -> Bool)?

    /// 手指拖動或慣性中(控制器的判斷,測試可模擬):這時不設 contentOffset。
    var isUserDriven: (() -> Bool)?

    /// 呼叫端已把真實高度寫進 delegate 用的高度記錄:重新向 delegate 要列高、重排,
    /// 並讓**參考點留在畫面上原來的位置**。位移只由 layout 負責(控制器不事後改 contentOffset,ADR-0014):
    /// - 跟隨最新:參考點是底部(離底距離不變)。
    /// - 閱讀中:參考點是讀者看的那一列(頂緣看得到的第一列,`ChatListLayoutMath.readingAnchor`)。
    ///   向 delegate 重要列高時,畫面外上方「layout 留著舊估計、高度記錄已量準」的列也會一起變成量準的高度
    ///   (實測 7 列合計 +1088pt),那些不在量到的列清單裡,逐列補位移補不全;所以量參考點實際移了多少、整段補回。
    /// 位移不能事先算好放進失效 context 的 `contentOffsetAdjustment`:它會被夾在「舊的」可捲範圍內(內容變高時補不滿,
    /// 實測少補 320pt),UIKit 重排時自己也會動位移。所以先重排、量參考點實際移了多少,再補回。
    func invalidateForMeasuredHeights() {
        guard let collectionView, let positioning else {
            invalidateLayout(with: Self.measuredContext())
            return
        }
        if isUserDriven?() ?? false {
            // 手指拖動、慣性中:只重排,不設 contentOffset(設了會被下一個觸控事件蓋掉、與手勢互相打架,`DragDriftTracker`)。
            // 實測畫面外(沒有 cell)的列變高時 UIKit 重排自己就保持得住讀者那列(UI 測試 `testOffscreenRowsGrowingWhileDraggingDoesNotMoveReader`);
            // 畫面上有 cell 的列在拖動中才變高無法事後補償(實測差 320pt),所以圖片、檔案卡片一出現就占好最終高度(ADR-0014 更新 2026-12-22)。
            invalidateLayout(with: Self.measuredContext())
            return
        }
        let reference = positioning.value.isPinnedToLatest ? ReferencePoint.bottom : readingReference(in: collectionView)
        let before = reference.position(in: self, collectionView)
        invalidateLayout(with: Self.measuredContext())
        collectionView.layoutIfNeeded()
        guard let before, let after = reference.position(in: self, collectionView) else { return }
        let shift = after - before
        guard abs(shift) > 0.5 else { return }
        probe?.noteLayoutAdjustment(points: shift)
        probe?.noteDirectOffsetSet()
        // 重排完才知道實際移了多少:直接補在 contentOffset 上(同一個 runloop 內、沒有畫出中間狀態)。
        // 第二個只帶 `contentOffsetAdjustment` 的失效 context 實測不會被採用(位移只多了內容增加的量)。
        collectionView.contentOffset.y += CGFloat(shift)
    }

    private static func measuredContext() -> UICollectionViewFlowLayoutInvalidationContext {
        let context = UICollectionViewFlowLayoutInvalidationContext()
        context.invalidateFlowLayoutDelegateMetrics = true
        context.invalidateFlowLayoutAttributes = true
        return context
    }

    /// 「參考點在畫面(列表框)上的 y」:底部是內容底端、列是它的頂緣。重排期間 UIKit 自己也可能動 contentOffset,
    /// 所以量的是畫面上的位置;補償量 = 重排後 − 重排前(參考點被推下去多少,位移就補多少)。
    private enum ReferencePoint {
        case bottom
        case row(IndexPath)
        case none

        @MainActor
        func position(in layout: ChatListLayout, _ collectionView: UICollectionView) -> Double? {
            switch self {
            case .bottom:
                return Double(layout.collectionViewContentSize.height - collectionView.contentOffset.y)
            case .none:
                return nil
            case .row(let indexPath):
                return layout.layoutAttributesForItem(at: indexPath).map { Double($0.frame.minY - collectionView.contentOffset.y) }
            }
        }
    }

    /// 讀者看的那一列;沒有可用的列時不補償。
    private func readingReference(in collectionView: UICollectionView) -> ReferencePoint {
        let visibleTop = Double(collectionView.contentOffset.y + collectionView.adjustedContentInset.top)
        let rect = CGRect(x: 0, y: visibleTop, width: collectionView.bounds.width, height: visibleHeight)
        let rows = (layoutAttributesForElements(in: rect) ?? []).compactMap { attributes -> ChatListLayoutMath.RowFrame? in
            guard attributes.representedElementCategory == .cell, isAnchorableItem?(attributes.indexPath.item) ?? true else { return nil }
            return ChatListLayoutMath.RowFrame(
                id: String(attributes.indexPath.item), minY: Double(attributes.frame.minY), maxY: Double(attributes.frame.maxY))
        }
        guard let anchor = ChatListLayoutMath.readingAnchor(in: rows, visibleTop: visibleTop, visibleBottom: visibleTop + visibleHeight),
              let item = Int(anchor.id) else { return .none }
        return .row(IndexPath(item: item, section: 0))
    }
}
#endif
