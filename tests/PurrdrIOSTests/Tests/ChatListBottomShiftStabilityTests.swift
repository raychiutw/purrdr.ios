#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import PurrdrFeatures

/// 貼底位移(內容比可見範圍矮時整份往下推)是「排好的 layout 的一部分」:只在重排(`prepare`)時決定,
/// 重排之間 UIKit 問到的 attributes 與內容高度必須一致(`testAgentFiles` 間歇紅的根因:
/// 位移每次被問到都用「當下」的內容高度與可見高度重算,內容高度短暫只有 316pt 時整份 cell 被推下去 250pt,
/// 之後位移算回 0,但 UIKit 沒有被通知重排,cell 就一直停在錯的位置)。
@Suite(.serialized)
@MainActor
struct ChatListBottomShiftStabilityTests {
    final class Source: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
        var count = 3
        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { count }
        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            collectionView.dequeueReusableCell(withReuseIdentifier: "c", for: indexPath)
        }
        func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
            CGSize(width: 390, height: 40)
        }
    }

    private func firstMinY(_ layout: ChatListLayout, _ view: UICollectionView) -> CGFloat? {
        layout.layoutAttributesForElements(in: CGRect(x: 0, y: -2000, width: 390, height: 4000))?
            .filter { $0.representedElementCategory == .cell }
            .map(\.frame.minY).min()
    }

    @Test func shiftOnlyChangesWhenLayoutIsInvalidated() async throws {
        let layout = ChatListLayout()
        let source = Source()
        let view = UICollectionView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), collectionViewLayout: layout)
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "c")
        view.dataSource = source
        view.delegate = source
        view.contentInsetAdjustmentBehavior = .never
        view.contentInset = UIEdgeInsets(top: 100, left: 0, bottom: 100, right: 0)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        window.addSubview(view)
        window.makeKeyAndVisible()
        view.layoutIfNeeded()

        let before = try #require(firstMinY(layout, view))
        let contentBefore = layout.collectionViewContentSize.height

        // 沒有重排,只有可見高度變了(inset 改變而沒通知 layout):UIKit 看到的 layout 輸出不可以悄悄變。
        view.contentInset.bottom = 300
        #expect(firstMinY(layout, view) == before, "沒有重排時 attributes 的位置不可變")
        #expect(layout.collectionViewContentSize.height == contentBefore, "沒有重排時內容高度不可變")

        // 通知重排後才採用新的可見高度。
        layout.invalidateLayout()
        view.layoutIfNeeded()
        let after = try #require(firstMinY(layout, view))
        #expect(after != before, "重排後要依新的可見高度貼底")
    }
}
#endif
