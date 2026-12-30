import Foundation
import Observation
import PurrdrCore

/// 一個聊天(pane)在主機上的 Send When Done 佇列(#305):Agent 做完後主機依序送出。
/// app 不再排入新訊息(入口已移除,#1193、#1718);舊版 app 或其他用戶端留在主機上的訊息仍要看得到、刪得掉,
/// 所以這裡保留讀回、跟著 `queue.changed` 更新、編輯、重排與刪除。
///
/// 主機沒有這項能力或這支裝置唯讀時不讀佇列。
@MainActor
@Observable
public final class SendWhenDoneModel {
    /// 這個 pane 排隊中的訊息，依送出順序。
    public private(set) var items: [SendWhenDoneItem] = []
    /// 佇列暫停的原因(泡泡上方說明);沒暫停是 `nil`。
    public private(set) var pause: SendWhenDonePause?
    /// 第一次讀回佇列後為 `true`。
    public private(set) var hasLoaded = false
    /// 刪除、重排失敗的說明;下一次操作成功時清掉。
    public private(set) var notice: DisplayedError?

    @ObservationIgnored private let host: (any SendWhenDoneHosting)?
    @ObservationIgnored private let paneID: String
    @ObservationIgnored private let sleep: Sleep

    /// - Parameter host: 主機端佇列;`nil` 是沒有主機服務的連線方式(SSH、Demo)。
    public init(host: (any SendWhenDoneHosting)?, paneID: String, sleep: @escaping Sleep = Sleeping.task) {
        self.host = host
        self.paneID = paneID
        self.sleep = sleep
    }

    /// 讀回佇列並跟著主機的推送更新，直到取消。連不上(含開聊天時就斷線)或連線斷了就退避後重連、重讀(1 秒起倍增、上限 30 秒)。
    public func run() async {
        guard let host else { return }
        var delay = Duration.seconds(1)
        while !Task.isCancelled {
            do {
                switch await host.readsSendWhenDoneQueue() {
                case false?: return
                case nil: throw HostServiceError.unreachable
                case true?: break
                }
                // 先訂閱再讀佇列:中間的變動不會漏掉。
                let changes = try await host.sendWhenDoneChanges()
                apply(try await host.sendWhenDoneQueues())
                delay = .seconds(1)
                for try await change in changes { apply(change.queue) }
            } catch is CancellationError {
                return
            } catch {
                // 連不上或連線結束:退避後重來。
            }
            do { try await sleep(delay) } catch { return }
            delay = min(delay * 2, .seconds(30))
        }
    }

    /// 刪除一則。已不在佇列(剛送出或別支裝置刪了)不算失敗。
    public func remove(_ id: SendWhenDoneItem.ID) async {
        _ = await removeItem(id)
    }

    /// 編輯:從佇列拿掉並交回文字(放回輸入框修改)。拿不掉(連線失敗、已送出)回 `nil`,訊息留在佇列。
    public func takeBack(_ id: SendWhenDoneItem.ID) async -> String? {
        guard let text = items.first(where: { $0.id == id })?.text else { return nil }
        return await removeItem(id) ? text : nil
    }

    /// 這則可不可以往前(`offset` < 0)或往後(> 0)移動 `offset` 格。
    public func canMove(_ id: SendWhenDoneItem.ID, by offset: Int) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        return items.indices.contains(index + offset)
    }

    /// 調整順序(送出的先後):這則往前或往後移動 `offset` 格。畫面先換、再請主機重排;
    /// 主機拒絕或連不上時換回原本的順序並留下說明,佇列已不同(剛送出或別支裝置改了)時重讀。
    public func move(_ id: SendWhenDoneItem.ID, by offset: Int) async {
        guard canMove(id, by: offset), let host, let index = items.firstIndex(where: { $0.id == id }) else { return }
        let before = items
        var reordered = items
        reordered.insert(reordered.remove(at: index), at: index + offset)
        items = reordered
        do {
            try await host.sendWhenDoneReorder(paneID: paneID, itemIDs: reordered.map(\.id))
            notice = nil
        } catch {
            items = before
            notice = DisplayedError(error: error)
            if let queues = try? await host.sendWhenDoneQueues() { apply(queues) }
        }
    }

    /// - Returns: 這則是不是被這次操作從佇列拿掉的。
    private func removeItem(_ id: SendWhenDoneItem.ID) async -> Bool {
        guard let host else { return false }
        do {
            try await host.sendWhenDoneRemove(paneID: paneID, itemID: id)
            notice = nil
            return true
        } catch HostServiceError.queueItemUnknown {
            // 已經不在佇列：重讀一次，畫面對齊主機。
            if let queues = try? await host.sendWhenDoneQueues() { apply(queues) }
            return false
        } catch {
            notice = DisplayedError(error: error)
            return false
        }
    }

    private func apply(_ queues: [SendWhenDoneQueue]) {
        apply(queues.first { $0.paneID == paneID } ?? SendWhenDoneQueue(paneID: paneID, items: []))
        hasLoaded = true
    }

    private func apply(_ queue: SendWhenDoneQueue) {
        guard queue.paneID == paneID else { return }
        items = queue.items
        pause = queue.pause
    }
}
