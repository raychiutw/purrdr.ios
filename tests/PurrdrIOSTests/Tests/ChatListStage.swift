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
struct ChatListStage<Source> {
    let window: UIWindow
    let scroll: UICollectionView
    let controller: ChatListViewController
    /// 掛載方式各自帶的東西:經 `ConversationView` 掛載是那個聊天;直接驅動 controller 時是讓某列變高的開關。
    var source: Source

    // MARK: - 放入內容

    var rowIDs: [String] {
        (scroll.dataSource as? UICollectionViewDiffableDataSource<Int, String>)?.snapshot().itemIdentifiers ?? []
    }

    /// 內容要經過假主機、model、SwiftUI 才到列表,列表自己看不到路上的東西:等看得到的結果出現,再等停穩。
    func arrive(
        _ what: String, allowingLoad: Bool = false, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
    ) async {
        let arrived = await pollUntil(limit: Settling.limit) {
            window.layoutIfNeeded()
            return condition()
        }
        if !arrived { Issue.record("到上限仍等不到:\(what)", sourceLocation: sourceLocation) }
        await settle(allowingLoad: allowingLoad, sourceLocation: sourceLocation)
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

    /// 停穩 = 列表自己沒有排著的事、畫面上的 cell 與 layout 位置一致,而且連續 `stableFrames` 個畫面版面完全沒變
    /// (SwiftUI 的更新與 hosted view 的尺寸回報都在畫面更新時送到)。到上限仍不穩定就記失敗並說明還在等什麼。
    /// 要斷言「之後不再跳動」的地方給 `Settling.quietFrames`。
    func settle(
        allowingLoad: Bool = false, stableFrames: Int = Settling.defaultFrames, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await Settling.wait(
            window: window, stableFrames: stableFrames, sourceLocation: sourceLocation,
            pending: { pending(allowingLoad: allowingLoad) }
        ) {
            [scroll.contentSize.debugDescription, scroll.contentOffset.debugDescription, "\(scroll.adjustedContentInset)",
             scroll.bounds.debugDescription, rowIDs.joined(separator: ",")]
                + scroll.visibleCells.map { $0.frame.debugDescription }.sorted()
        }
    }

    private func pending(allowingLoad: Bool) -> [String] {
        var pending = controller.pendingWorkForTesting(includingLoads: !allowingLoad)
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

extension ChatListStage where Source == ConversationLayoutTests.Mounted {
    var mounted: ConversationLayoutTests.Mounted {
        get { source }
        set { source = newValue }
    }
}

extension ChatListStage where Source == ChatListInPlaceGrowthTests.GrowGate {
    var gate: ChatListInPlaceGrowthTests.GrowGate { source }
}

/// 「停穩」的共同原則(聊天列表與輸入框):沒有排著的事,而且連續幾個畫面版面都沒變。依畫面數,不依固定時間。
@MainActor
enum Settling {
    /// 等內容、等停穩、等下一個畫面的上限;只影響失敗時多久才報。
    static let limit: Duration = .seconds(10)
    /// 一般情況:兩個畫面沒變。
    static let defaultFrames = 2
    /// 反向斷言(「之後不再跳動、不再重疊、不再空白」)用:晚幾個畫面才補位或重排的工作也要量得到。
    /// 控制器最長的排程是鍵盤動畫(約 0.3 秒,18 個畫面)與約 0.1 秒的內容批次(6 個畫面),30 個畫面蓋得過。
    static let quietFrames = 30

    static func wait(
        window: UIWindow, layout: Bool = true, stableFrames: Int = defaultFrames, sourceLocation: SourceLocation = #_sourceLocation,
        pending: () -> [String] = { [] }, snapshot: () -> [String]
    ) async {
        var last: [String]?
        var unchanged = 0
        var reason: [String] = []
        let settled = await pollUntil(limit: limit, interval: .zero) {
            guard await nextFrame(sourceLocation: sourceLocation) else { return false }
            // `layout: false`:量「畫面上實際出現過什麼」時不代列表排版。
            if layout { window.layoutIfNeeded() }
            reason = pending()
            let now = snapshot()
            unchanged = reason.isEmpty && now == last ? unchanged + 1 : 0
            if reason.isEmpty, now != last { reason = ["版面還在變"] }
            last = now
            return unchanged >= stableFrames
        }
        if !settled { Issue.record("到上限仍不穩定,還在等:\(reason.joined(separator: "、"))", sourceLocation: sourceLocation) }
    }

    /// 下一次畫面更新之後返回 `true`。畫面到上限仍沒更新記一筆失敗回 `false`;task 被取消也回 `false`(不會永久掛住)。
    @discardableResult
    static func nextFrame(sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
        let tick = FrameTick()
        let fired = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                tick.start(continuation, limit: limit)
            }
        } onCancel: {
            Task { @MainActor in tick.finish(false) }
        }
        if !fired, !Task.isCancelled { Issue.record("\(limit) 內畫面沒有更新(CADisplayLink 沒有觸發)", sourceLocation: sourceLocation) }
        return fired
    }

    /// 排到主佇列後面的工作跑完才返回(不等畫面更新)。
    static func mainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

/// 一次畫面更新的等待;畫面更新、到上限、取消三者先到先算。
@MainActor
private final class FrameTick: NSObject {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var link: CADisplayLink?
    private var isFinished = false

    func start(_ continuation: CheckedContinuation<Bool, Never>, limit: Duration) {
        guard !isFinished, !Task.isCancelled else { return continuation.resume(returning: false) }
        self.continuation = continuation
        let link = CADisplayLink(target: self, selector: #selector(fire))
        link.add(to: .main, forMode: .common)
        self.link = link
        // fixedWait: 等畫面更新的上限;正常由 CADisplayLink 先到,畫面不更新時才走到。
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Int(limit.components.seconds))) { [weak self] in self?.finish(false) }
    }

    @objc private func fire() { finish(true) }

    func finish(_ fired: Bool) {
        isFinished = true
        link?.invalidate()
        link = nil
        continuation?.resume(returning: fired)
        continuation = nil
    }
}
#endif
