#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 往下拉重新載入:內容放得下的空狀態也要拉得動;沒有重新載入的頁面維持放得下就不彈。
@Suite(.serialized)
@MainActor
struct PullToReloadTests {
    @Test("整頁空狀態:能重新載入就有系統的轉圈而且拉得動,不能重新載入就都沒有", arguments: [true, false])
    func emptyStateCanBePulled(reloads: Bool) async throws {
        let empty = ContentUnavailableView("No Agents", systemImage: "bubble").scrollableEmptyState()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = UIHostingController(rootView: Group {
            if reloads { empty.pullToReload {} } else { empty }
        })
        window.isHidden = false
        defer { window.isHidden = true }
        await Settling.wait(window: window, pending: { first(UIScrollView.self, in: window) == nil ? ["捲動容器還沒出現"] : [] }) {
            ["\(first(UIScrollView.self, in: window)?.alwaysBounceVertical ?? false)"]
        }

        let scrollView = try #require(first(UIScrollView.self, in: window))

        #expect((scrollView.refreshControl != nil) == reloads)
        #expect(scrollView.alwaysBounceVertical == reloads)
    }

    @Test("聊天的整頁說明(Agent 已結束):手指按在說明上往下拉,拉的是有重新載入的訊息列表")
    func endedChatCanBePulled() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.modifiedLine("session.snapshot.ndjson") { SnapshotEdit.removeAgent("w1:p6", in: &$0) })
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: "w1:p6",
            knownSessionID: "00000000-0000-0000-0000-000000000001", cache: InMemoryConversationCache())
        await model.poll()
        #expect(model.phase == .agentGone)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: NavigationStack { ConversationView(model: model) })
        window.isHidden = false
        defer { window.isHidden = true }
        await Settling.wait(window: window, pending: { first(UICollectionView.self, in: window) == nil ? ["訊息列表還沒出現"] : [] }) {
            ["\(first(UICollectionView.self, in: window)?.frame ?? .zero)"]
        }
        let list = try #require(first(UICollectionView.self, in: window))
        #expect(list.refreshControl != nil)

        let missed = stride(from: 300.0, through: 560.0, by: 20).filter { y in
            window.hitTest(CGPoint(x: 195, y: y), with: nil)?.isDescendant(of: list) != true
        }

        #expect(missed.isEmpty, "這些高度按下去拉不到列表:\(missed)")
    }

    private func first<V: UIView>(_ type: V.Type, in view: UIView) -> V? {
        if let found = view as? V { return found }
        return view.subviews.lazy.compactMap { first(type, in: $0) }.first
    }
}
#endif
