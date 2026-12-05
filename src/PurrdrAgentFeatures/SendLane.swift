import Foundation

/// 依序送出(#892):同一個對話(pane)的送出一次只跑一則,照呼叫順序;不同對話不互等。
/// 每台主機一份,聊天的送出、重試與離線佇列的補送共用,Agent 收到的順序和使用者送出的順序一樣。
@MainActor
public final class SendLane {
    /// 正在送出的 pane。
    private var busy: Set<String> = []
    /// 在等輪到自己的送出(依呼叫順序)。
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    /// 輪到這個 pane 時才執行 `body`,回傳它的結果。等待中被取消仍照順序輪到,由 `body` 自己處理取消。
    public func run<T: Sendable>(pane: String, _ body: @escaping @MainActor () async -> T) async -> T {
        if busy.contains(pane) {
            // 前一則結束時把位子直接交給這一則(`busy` 不移除),後到的插不了隊。
            await withCheckedContinuation { waiting[pane, default: []].append($0) }
        } else {
            busy.insert(pane)
        }
        defer { release(pane) }
        return await body()
    }

    private func release(_ pane: String) {
        if var queue = waiting[pane], !queue.isEmpty {
            let next = queue.removeFirst()
            waiting[pane] = queue
            next.resume()
        } else {
            waiting[pane] = nil
            busy.remove(pane)
        }
    }
}
