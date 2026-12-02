import Foundation
import PurrdrCore

/// 一個聊天跟著主機事件日誌即時更新(串流,#762):啟動後第一份更新到達才算接手,之後每次觸發續讀。
/// 沒有日誌(舊主機、沒有主機 ID)或讀取失敗時不接手,聊天維持對話紀錄追蹤。
@MainActor
package final class JournalLiveFeed {
    package var onUpdate: (@MainActor (ConversationLiveUpdate, _ isInitial: Bool) -> Void)?
    /// 已經有更新送出:時間軸以日誌為準。
    package private(set) var isActive = false

    private let syncProvider: @Sendable () async -> ConversationReplicaSync?
    private let chatKey: String
    private let limit: Int
    private var path: String?
    private var task: Task<Void, Never>?
    private var trigger: AsyncStream<Void>.Continuation?
    private var generation = 0

    package init(sync: @escaping @Sendable () async -> ConversationReplicaSync?, chatKey: String, limit: Int) {
        self.syncProvider = sync
        self.chatKey = chatKey
        self.limit = limit
    }

    /// 開始跟隨 `path`;已經在跟隨同一個路徑就什麼都不做。
    package func start(path: String) {
        guard path != self.path || task == nil else { return }
        stop()
        self.path = path
        generation += 1
        let startedGeneration = generation
        let (triggers, continuation) = AsyncStream<Void>.makeStream()
        trigger = continuation
        let syncProvider = syncProvider
        let chatKey = chatKey
        let limit = limit
        task = Task { [weak self] in
            guard let sync = await syncProvider() else { return }
            let follower = ConversationJournalFollower(sync: sync, path: path, chatKey: chatKey, limit: limit)
            var isFirst = true
            do {
                for try await update in follower.updates(triggers: triggers) {
                    guard let self, self.generation == startedGeneration else { return }
                    self.isActive = true
                    self.onUpdate?(update, isFirst)
                    isFirst = false
                }
            } catch {}
            if let self, self.generation == startedGeneration { self.isActive = false }
        }
    }

    package func stop() {
        generation += 1
        task?.cancel()
        task = nil
        trigger?.finish()
        trigger = nil
        path = nil
        isActive = false
    }

    /// 對話紀錄有新內容:續讀日誌。
    package func nudge() {
        trigger?.yield()
    }
}
