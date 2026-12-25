#if os(iOS)
import Foundation
import QuartzCore
import Testing
import UIKit
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 聊天列表 iOS 測試共用的舞台(#1676):放入內容、等到停穩、讀位置。掛載方式有兩種——經真正的 `ConversationView`
/// (`ChatSelfSizingTests.rig`)或直接驅動 `ChatListViewController`(`ChatListInPlaceGrowthTests.makeHarness`),之後的操作都一樣。
@MainActor
struct ChatListStage {
    let window: UIWindow
    let scroll: UICollectionView
    let controller: ChatListViewController
    /// 經 `ConversationView` 掛載時的聊天(直接驅動 controller 時沒有)。
    var mounted: ConversationLayoutTests.Mounted!
    /// 直接驅動 controller 時,讓某一列的 hosted view 自己變高的開關。
    var gate: ChatListInPlaceGrowthTests.GrowGate!

    // MARK: - 放入內容

    var rowIDs: [String] {
        (scroll.dataSource as? UICollectionViewDiffableDataSource<Int, String>)?.snapshot().itemIdentifiers ?? []
    }

    /// 內容要經過假主機、model、SwiftUI 才到列表,列表自己看不到路上的東西:等看得到的結果出現,再等停穩。
    func arrive(
        _ what: String, allowingOlderLoad: Bool = false, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
    ) async {
        let arrived = await pollUntil(limit: Self.limit) {
            window.layoutIfNeeded()
            return condition()
        }
        if !arrived { Issue.record("到上限仍等不到:\(what)", sourceLocation: sourceLocation) }
        await settle(allowingOlderLoad: allowingOlderLoad, sourceLocation: sourceLocation)
    }

    /// 模擬讀者用手指把列表拉到某個位置:照 UIScrollView 委派的順序呼叫(開始拖曳、結束拖曳),
    /// 位移本身在沒有委派的情況下設定(測試裡 `isDragging` 不會是 true,`scrollViewDidScroll` 會被當成程式捲動)。
    func scrollAsReader(toY y: CGFloat) async {
        controller.scrollViewWillBeginDragging(scroll)
        setOffsetWithoutDelegate(y)
        controller.scrollViewDidEndDragging(scroll, willDecelerate: false)
        await settle()
    }

    func setOffsetWithoutDelegate(_ y: CGFloat) {
        let delegate = scroll.delegate
        scroll.delegate = nil
        scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        window.layoutIfNeeded()
        scroll.delegate = delegate
    }

    // MARK: - 等到停穩

    static let limit: Duration = .seconds(10)

    /// 停穩 = 列表自己沒有排著的事、畫面上的 cell 與 layout 位置一致,而且畫過兩個畫面後版面完全沒變
    /// (SwiftUI 的更新與 hosted view 的尺寸回報都在畫面更新時送到)。到上限仍不穩定就記失敗並說明還在等什麼。
    func settle(allowingOlderLoad: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) async {
        await Settling.wait(window: window, sourceLocation: sourceLocation, pending: { pending(allowingOlderLoad: allowingOlderLoad) }) {
            [scroll.contentSize.debugDescription, scroll.contentOffset.debugDescription, "\(scroll.adjustedContentInset)",
             scroll.bounds.debugDescription, rowIDs.joined(separator: ",")]
                + scroll.visibleCells.map { $0.frame.debugDescription }.sorted()
        }
    }

    private func pending(allowingOlderLoad: Bool) -> [String] {
        var pending = controller.pendingWorkForTesting
        if !allowingOlderLoad, controller.isOlderPageLoadingForTesting { pending.append("往上補讀中") }
        let layout = scroll.collectionViewLayout
        for cell in scroll.visibleCells {
            guard let indexPath = scroll.indexPath(for: cell), let attributes = layout.layoutAttributesForItem(at: indexPath) else { continue }
            if abs(cell.frame.minY - attributes.frame.minY) > 1 || abs(cell.frame.height - attributes.frame.height) > 1 {
                pending.append("cell \(indexPath.item) 與 layout 位置不一致")
            }
        }
        return pending
    }

    // MARK: - 讀位置

    var distanceFromBottom: Int { ChatSelfSizingTests.distanceFromBottom(scroll) }
}

/// 「停穩」的共同原則(聊天列表與輸入框):沒有排著的事,而且連畫兩個畫面版面都沒變。不靠固定時間。
@MainActor
enum Settling {
    static func wait(
        window: UIWindow, layout: Bool = true, sourceLocation: SourceLocation = #_sourceLocation,
        pending: () -> [String] = { [] }, snapshot: () -> [String]
    ) async {
        var last: [String]?
        var unchanged = 0
        var reason: [String] = []
        let settled = await pollUntil(limit: ChatListStage.limit, interval: .zero) {
            await nextFrame()
            // `layout: false`:量「畫面上實際出現過什麼」時不代列表排版。
            if layout { window.layoutIfNeeded() }
            reason = pending()
            let now = snapshot()
            unchanged = reason.isEmpty && now == last ? unchanged + 1 : 0
            if reason.isEmpty, now != last { reason = ["版面還在變"] }
            last = now
            return unchanged >= 2
        }
        if !settled { Issue.record("到上限仍不穩定,還在等:\(reason.joined(separator: "、"))", sourceLocation: sourceLocation) }
    }

    /// 下一次畫面更新之後返回。
    static func nextFrame() async {
        final class Tick: NSObject {
            var continuation: CheckedContinuation<Void, Never>?
            @objc func fire(_ link: CADisplayLink) {
                link.invalidate()
                continuation?.resume()
                continuation = nil
            }
        }
        let tick = Tick()
        await withCheckedContinuation { continuation in
            tick.continuation = continuation
            CADisplayLink(target: tick, selector: #selector(Tick.fire(_:))).add(to: .main, forMode: .common)
        }
    }

    /// 排到主佇列後面的工作跑完才返回(不等畫面更新)。
    static func mainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
#endif
