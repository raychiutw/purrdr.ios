import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 返回列表的轉場期間(畫面已經在離開)不再套用新的對話紀錄:每則追加都會讓整個聊天畫面重算與重排,
/// 全部塞在 pop 動畫裡,造成開頭停滯與尾段凍結。離開中暫停套用、回來(取消返回、從子頁回來)再接上。
@MainActor
@Suite("聊天離開中:暫停套用追蹤內容")
struct ConversationLeavingTests {
    typealias W = ConversationWorkingOpenTests
    typealias R = ConversationReadableMessageTests

    private func openedModel() async throws -> (ConversationModel, FakeHostConnection, Task<Void, Never>) {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await R.answering(connection, lines: W.lines)
        let model = R.model(connection)
        let chat = try await R.open(model, connection)
        return (model, connection, chat)
    }

    private func append(_ connection: FakeHostConnection, index: Int, from cursor: Int) async throws -> Int {
        let added = W.toolPair(index)
        let end = cursor + added.reduce(0) { $0 + $1.utf8.count + 1 }
        try await connection.send(.appended(TranscriptChunk(start: cursor, end: end, lines: added)), toFollow: 0)
        return end
    }

    @Test("離開中收到的追蹤內容先不套用,回來之後才接上")
    func holdsAppendsWhileLeaving() async throws {
        let (model, connection, chat) = try await openedModel()
        defer { chat.cancel() }
        let before = try #require(model.cacheSnapshot()).messages.count

        let list = model.attachList()
        list.setLeaving(true)
        _ = try await append(connection, index: 600, from: W.size)
        try await waitUntil(waitingFor: "追蹤內容停在離開中") { model.isHoldingFollowForLeaving }
        #expect(model.cacheSnapshot()?.messages.count == before, "離開中不該套用新內容")

        list.setLeaving(false)
        try await waitUntil { model.cacheSnapshot()?.messages.count ?? 0 > before }
    }

    @Test("離開中被取消(返回完成、run 結束)不會卡住")
    func cancelWhileLeavingDoesNotHang() async throws {
        let (model, connection, chat) = try await openedModel()
        let list = model.attachList()
        list.setLeaving(true)
        _ = try await append(connection, index: 601, from: W.size)
        try await waitUntil(waitingFor: "追蹤內容停在離開中") { model.isHoldingFollowForLeaving }
        chat.cancel()
        await chat.value
        withExtendedLifetime(list) {}
    }

    @Test("沒有離開時照常即時套用")
    func appliesImmediatelyWhenNotLeaving() async throws {
        let (model, connection, chat) = try await openedModel()
        defer { chat.cancel() }
        let before = try #require(model.cacheSnapshot()).messages.count
        _ = try await append(connection, index: 602, from: W.size)
        try await waitUntil { model.cacheSnapshot()?.messages.count ?? 0 > before }
    }

    // MARK: - #1502 列表換新(聊天 ⇄ 終端機切換)

    @Test("離開中的列表被拆掉:離開中跟著歸還,新內容照常套用")
    func detachedListReleasesLeaving() async throws {
        let (model, connection, chat) = try await openedModel()
        defer { chat.cancel() }
        let before = try #require(model.cacheSnapshot()).messages.count

        let old = model.attachList()
        old.setLeaving(true)
        old.detach()
        let fresh = model.attachList()
        defer { withExtendedLifetime(fresh) {} }

        _ = try await append(connection, index: 603, from: W.size)
        try await waitUntil { model.cacheSnapshot()?.messages.count ?? 0 > before }
    }

    @Test("離開中的列表沒拆就被釋放:離開中一樣歸還")
    func releasedListReleasesLeaving() async throws {
        let (model, connection, chat) = try await openedModel()
        defer { chat.cancel() }
        let before = try #require(model.cacheSnapshot()).messages.count

        do {
            let old = model.attachList()
            old.setLeaving(true)
        }
        _ = try await append(connection, index: 604, from: W.size)
        try await waitUntil { model.cacheSnapshot()?.messages.count ?? 0 > before }
    }

    @Test("另一個列表仍在離開中:一個回來不算全部回來")
    func anotherLeavingListStillHolds() async throws {
        let (model, connection, chat) = try await openedModel()
        defer { chat.cancel() }
        let before = try #require(model.cacheSnapshot()).messages.count

        let first = model.attachList()
        let second = model.attachList()
        first.setLeaving(true)
        second.setLeaving(true)
        second.setLeaving(false)
        #expect(model.isListLeaving, "first 還沒回來,仍算離開中")
        _ = try await append(connection, index: 605, from: W.size)
        first.setLeaving(false)
        #expect(!model.isListLeaving)
        try await waitUntil { model.cacheSnapshot()?.messages.count ?? 0 > before }
    }

    @Test("舊列表晚到的拆除不會清掉新列表的時間軸接收者")
    func lateDetachKeepsNewListObserver() async throws {
        let (model, connection, chat) = try await openedModel()
        defer { chat.cancel() }

        let old = model.attachList()
        let fresh = model.attachList()
        let received = Counter()
        fresh.onTimelineUpdate = { _ in received.count += 1 }
        old.detach()

        _ = try await append(connection, index: 606, from: W.size)
        try await waitUntil { await MainActor.run { received.count > 0 } }
        withExtendedLifetime(fresh) {}
    }

    @Test("同一個聊天掛著兩個列表(iPad 兩欄、多視窗):兩個都收到時間軸變更")
    func everyAttachedListReceivesTimeline() async throws {
        let (model, connection, chat) = try await openedModel()
        defer { chat.cancel() }

        let left = model.attachList()
        let right = model.attachList()
        let left_ = Counter()
        let right_ = Counter()
        left.onTimelineUpdate = { _ in left_.count += 1 }
        right.onTimelineUpdate = { _ in right_.count += 1 }

        _ = try await append(connection, index: 607, from: W.size)
        try await waitUntil { await MainActor.run { left_.count > 0 && right_.count > 0 } }
        withExtendedLifetime((left, right)) {}
    }
}

@MainActor
private final class Counter {
    var count = 0
}
