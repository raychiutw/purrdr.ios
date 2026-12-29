import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Send When Done 佇列(#305):app 不再排入新訊息(#1193、#1718),主機上既有的訊息仍要看得到、整理得了。
@MainActor
@Suite("Send When Done")
struct SendWhenDoneTests {
    static let paneID = "w1:p1"

    static func item(_ id: String, _ text: String = "跑測試", session: String = "s-1") -> SendWhenDoneItem {
        SendWhenDoneItem(id: id, text: text, expectedSession: session)
    }

    /// 開始 `run()` 並等它讀完第一次佇列。
    static func running(_ model: SendWhenDoneModel, host: FakeSendWhenDoneHost) async throws -> Task<Void, Never> {
        let task = Task { await model.run() }
        try await waitUntil { await host.calls.contains(.queues) && model.hasLoaded }
        return task
    }

    @Test("讀到自己這個 pane 的佇列與暫停原因，別的 pane 不顯示")
    func loadsOwnPaneQueue() async throws {
        let host = FakeSendWhenDoneHost(queues: [
            SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1"), Self.item("q2", "再來一則")], pause: .sessionChanged),
            SendWhenDoneQueue(paneID: "w2:p1", items: [Self.item("q9")]),
        ])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }

        #expect(model.items == [Self.item("q1"), Self.item("q2", "再來一則")])
        #expect(model.pause == .sessionChanged)
    }

    @Test("開聊天時連不上主機:重連後舊佇列照樣出現(#1718)")
    func readsQueueAfterReconnect() async throws {
        let host = FakeSendWhenDoneHost(
            readsQueue: nil,
            queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in await host.setReadsQueue(true) })
        let task = Task { await model.run() }
        defer { task.cancel() }

        try await waitUntil { model.hasLoaded }
        #expect(model.items == [Self.item("q1")])
    }

    @Test("調整順序:往前移動一格,送出重排請求、畫面換成新順序")
    func movesItemUp() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1"), Self.item("q2"), Self.item("q3")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }

        await model.move("q3", by: -1)

        #expect(model.items.map(\.id) == ["q1", "q3", "q2"])
        #expect(await host.calls.contains(.reorder(paneID: Self.paneID, itemIDs: ["q1", "q3", "q2"])))
        #expect(model.notice == nil)
    }

    @Test("調整順序:頭尾不能再移出去,不送請求")
    func cannotMovePastEnds() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1"), Self.item("q2")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }

        #expect(!model.canMove("q1", by: -1))
        #expect(model.canMove("q1", by: 1))
        #expect(!model.canMove("q2", by: 1))
        await model.move("q1", by: -1)

        #expect(model.items.map(\.id) == ["q1", "q2"])
        #expect(await !host.calls.contains { if case .reorder = $0 { true } else { false } })
    }

    @Test("調整順序:主機拒絕時換回原本的順序並說明")
    func moveFailureRestoresOrder() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1"), Self.item("q2")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }
        await host.setFailure(HostServiceError.unreachable)

        await model.move("q2", by: -1)

        #expect(model.items.map(\.id) == ["q1", "q2"])
        #expect(model.notice != nil)
    }

    @Test("主機推 queue.changed:更新自己的佇列，別的 pane 的變動略過")
    func appliesPushedChanges() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1"), Self.item("q2")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }

        await host.push(SendWhenDoneChange(queue: SendWhenDoneQueue(paneID: "w2:p1", items: [Self.item("q7")])))
        await host.push(SendWhenDoneChange(queue: SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q2")]), sentItemID: "q1"))
        try await waitUntil { model.items.count == 1 }

        #expect(model.items == [Self.item("q2")])
        #expect(model.pause == nil)
    }

    @Test("連線斷了:退避後重開變動串流並重新讀佇列")
    func reconnectsAfterDrop() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }

        await host.dropConnection()
        try await waitUntil {
            let opened = await host.changeStreamsOpened
            let reads = await host.calls.filter { $0 == .queues }.count
            return opened == 2 && reads == 2
        }

        #expect(await host.changeStreamsOpened == 2)
        #expect(await host.calls.filter { $0 == .queues }.count == 2)
    }

    @Test("唯讀裝置:不讀佇列")
    func readOnlyDeviceDoesNotReadQueue() async {
        let host = FakeSendWhenDoneHost(readsQueue: false)
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        await model.run()

        #expect(!model.hasLoaded)
        #expect(await host.calls.isEmpty)
    }

    @Test("刪除:送 queue.remove;已不在佇列也算刪掉並重讀")
    func removeDeletesAndToleratesUnknown() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1"), Self.item("q2")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }

        await model.remove("q1")
        try await waitUntil { model.items.count == 1 }
        #expect(model.items.map(\.id) == ["q2"])

        await model.remove("q1")
        #expect(model.notice == nil)
    }

    @Test("編輯:從佇列拿掉並交回文字，放回輸入框")
    func takeBackRemovesAndReturnsText() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1", "改一下標題")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }

        let text = await model.takeBack("q1")

        #expect(text == "改一下標題")
        #expect(await host.calls.contains(.remove(paneID: Self.paneID, itemID: "q1")))
    }

    @Test("編輯:刪除失敗(連線錯誤)時文字不丟，也不放回(仍在主機佇列)")
    func takeBackKeepsItemWhenRemoveFails() async throws {
        let host = FakeSendWhenDoneHost(queues: [SendWhenDoneQueue(paneID: Self.paneID, items: [Self.item("q1", "改一下標題")])])
        let model = SendWhenDoneModel(host: host, paneID: Self.paneID, sleep: { _ in })
        let task = try await Self.running(model, host: host)
        defer { task.cancel() }
        await host.setFailure(HostServiceError.connectionLost)

        let text = await model.takeBack("q1")

        #expect(text == nil)
        #expect(model.items.map(\.id) == ["q1"])
        #expect(model.notice != nil)
    }
}
