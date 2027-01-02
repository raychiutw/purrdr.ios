#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 返回列表的轉場期間(聊天畫面已經在離開)不再套用新內容:追加內容會讓整個聊天重算與重排,全塞進 pop 動畫裡。
/// 這裡用真正的 `ChatListViewController`:`viewWillDisappear` 之後進來的內容先留著,`viewWillAppear`(取消返回、從子頁回來)再接上。
@Suite(.serialized)
@MainActor
struct ChatListLeavingIOSTests {
    static let layoutTests = ConversationLayoutTests()

    @Test("離開中進來的新訊息先不顯示,回來之後才接上")
    func holdsNewContentWhileLeaving() async throws {
        var mounted = try await Self.layoutTests.open(window: Array(ConversationLayoutTests.lines[0...12]))
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Self.layoutTests.waitForFollow(mounted)
        let stage = try ChatSelfSizingTests().stage(mounted)
        await stage.arrive("聊天內容") { !stage.rowIDs.isEmpty }
        let collection = stage.scroll, controller = stage.controller
        let before = collection.numberOfItems(inSection: 0)
        #expect(before > 0)

        controller.beginAppearanceTransition(false, animated: false)
        controller.endAppearanceTransition()
        try await Self.layoutTests.push(ConversationLayoutTests.textLine(950, "離開中進來的訊息"), to: &mounted)
        // 明確訊號:model 收到了訊息、因為離開中而扣著;之後等畫面停穩,列表仍不該套用。
        await stage.arrive("model 扣住離開中的訊息") { mounted.model.isHoldingUpdatesForTesting }
        #expect(collection.numberOfItems(inSection: 0) == before, "離開中不該套用新內容")

        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        await stage.arrive("回來之後接上離開中收到的內容") { collection.numberOfItems(inSection: 0) > before }
        #expect(collection.numberOfItems(inSection: 0) > before, "回來之後要接上離開中收到的內容")
    }

    @Test("沒有離開時新訊息照常顯示")
    func appliesNewContentWhenNotLeaving() async throws {
        var mounted = try await Self.layoutTests.open(window: Array(ConversationLayoutTests.lines[0...12]))
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Self.layoutTests.waitForFollow(mounted)
        let stage = try ChatSelfSizingTests().stage(mounted)
        await stage.arrive("聊天內容") { !stage.rowIDs.isEmpty }
        let collection = stage.scroll
        let before = collection.numberOfItems(inSection: 0)

        try await Self.layoutTests.push(ConversationLayoutTests.textLine(951, "照常進來的訊息"), to: &mounted)
        await stage.arrive("照常進來的訊息") { collection.numberOfItems(inSection: 0) > before }
        #expect(collection.numberOfItems(inSection: 0) > before)
    }
    /// 聊天 ⇄ 終端機切換(#1193)是同一頁換內容:聊天的列表 controller 被拆掉,切回來是新的 controller、同一個 model。
    /// 舊 controller 的 `viewWillDisappear` 把 model 設成離開中,新 controller 自己的旗標是 false,`viewWillAppear` 不會解除。
    @Test("聊天切到終端機再切回(換新的列表 controller):新訊息照常顯示")
    func newControllerAfterTerminalRoundTripAppliesContent() async throws {
        var mounted = try await Self.layoutTests.open(window: Array(ConversationLayoutTests.lines[0...12]))
        defer { mounted.chat.cancel(); mounted.window.isHidden = true }
        try await Self.layoutTests.waitForFollow(mounted)
        let collection = try #require(ConversationLayoutTests.findCollectionView(mounted.window))
        let old = try #require(DiagnosticRecorderIOSTests.controller(of: collection))
        let model = mounted.model
        // waitForFollow 只代表主機收到追蹤請求,model 可能還沒套用第一批內容:等到內容真的進了 model 才取基準。
        let loaded = await pollUntil { model.cacheSnapshot() != nil }
        try #require(loaded, "聊天內容沒有載入")
        let before = try #require(model.cacheSnapshot()).messages.count

        // 切到終端機:舊的列表 controller 離開後被拆掉(SwiftUI 的 dismantleUIViewController)。
        old.beginAppearanceTransition(false, animated: false)
        old.endAppearanceTransition()
        old.detach()
        // 切回聊天:SwiftUI 建新的 controller(同 makeUIViewController 的做法),它出現。
        let fresh = ChatListViewController()
        fresh.model = model
        fresh.attachment = model.attachList()
        fresh.beginAppearanceTransition(true, animated: false)
        fresh.endAppearanceTransition()

        try await Self.layoutTests.push(ConversationLayoutTests.textLine(952, "切回聊天後進來的訊息"), to: &mounted)
        let applied = await pollUntil { (model.cacheSnapshot()?.messages.count ?? 0) > before }
        #expect(applied, "切回聊天後新訊息應該套用,不該卡在離開中")
    }
}
#endif
