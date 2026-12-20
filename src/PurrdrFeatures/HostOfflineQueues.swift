import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH

/// 各主機的離線佇列(#301、#759):每台主機一份,同一台的聊天共用;第一次用到時從本機讀回。
@MainActor
package final class HostOfflineQueues {
    private let store: any OfflineQueueStore
    private var queues: [HostSelection: OfflineQueue] = [:]
    private var lanes: [HostSelection: SendLane] = [:]
    /// 補送時用的 herdr client(由連線那一側提供);沒有就不補送。
    var client: @MainActor (HostSelection) -> HerdrClient? = { _ in nil }
    /// 送出診斷事件的入口(#1540):這台主機的依序送出線(聊天送出、重試、離線補送共用)在這裡記每次送進主機。
    package var diagnosticEvents: @MainActor () -> DiagnosticEvents = { .discarding }

    package init(store: any OfflineQueueStore) {
        self.store = store
    }

    /// 這台主機的依序送出(#892):聊天的送出與佇列的補送共用。
    package func lane(for host: HostSelection) -> SendLane {
        if let existing = lanes[host] { return existing }
        let lane = SendLane(diagnostics: { [weak self] in self?.diagnosticEvents() ?? .discarding })
        lanes[host] = lane
        return lane
    }

    /// 補送前以新鮮的快照確認 Agent 目前的狀態。
    package func queue(for host: HostSelection) -> OfflineQueue {
        if let existing = queues[host] { return existing }
        let queue = OfflineQueue(host: host.storedValue, store: store, lane: lane(for: host)) { [weak self] text, destination in
            guard let client = self?.client(host) else { return .notSent(.rejected("")) }
            return await SafeSend(client: client).send(text, to: destination)
        }
        queues[host] = queue
        return queue
    }

    /// 丟掉記憶體裡的佇列並清空本機存的。
    func discard(_ host: HostSelection) {
        queues[host] = nil
        store.save([], host: host.storedValue)
    }
}
