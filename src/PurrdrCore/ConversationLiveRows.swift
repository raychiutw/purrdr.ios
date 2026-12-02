import Foundation

/// 聊天列表一次更新:新的訊息列與相對上一版的有序增量。
public struct ConversationLiveUpdate: Sendable, Equatable {
    public var messages: [TranscriptMessage]
    public var increment: ChatListIncrement

    /// 時間軸要怎麼套用這次更新。
    public enum TimelineInput: Sendable, Equatable {
        /// 只有尾端新增:接在後面,舊列不動。
        case append([TranscriptMessage])
        /// 其他(第一次、更正、修剪):整份換上,時間軸沿用列身分。
        case replaceAll([TranscriptMessage])
    }

    /// `isInitial`:時間軸上的內容來自別的來源(例如對話紀錄追蹤),第一次一定整份換上。
    public func timelineInput(isInitial: Bool) -> TimelineInput {
        guard !isInitial, increment.reconfiguredIDs.isEmpty, increment.operations.count == 1,
              case .insert(let insertedIDs, let afterID) = increment.operations[0], !insertedIDs.isEmpty,
              messages.suffix(insertedIDs.count).map(\.id) == insertedIDs
        else { return .replaceAll(messages) }
        let previousIndex = messages.count - insertedIDs.count - 1
        guard afterID == (previousIndex >= 0 ? messages[previousIndex].id : nil) else { return .replaceAll(messages) }
        return .append(Array(messages.suffix(insertedIDs.count)))
    }
}

/// 事件日誌副本換成聊天列(串流即時部分,#762):同 id 只有一列,更正就地取代、列身分不變。
public struct ConversationLiveRows: Sendable, Equatable {
    public private(set) var messages: [TranscriptMessage] = []
    /// 最多保留最後幾則訊息(長對話的重建成本有上限)。
    private let limit: Int

    public init(limit: Int = .max) {
        self.limit = limit
    }

    /// 以最新的副本重算列;回傳相對上一版的增量,沒有變化時是 `nil`。看不懂的事件不成為列。
    public mutating func apply(_ replica: ConversationReplica) -> ConversationLiveUpdate? {
        var seenIDs = Set<String>()
        var decoded: [TranscriptMessage] = []
        for entry in replica.entries {
            guard let message = JournalMessageDecoder.decode(entry.message), seenIDs.insert(message.id).inserted else { continue }
            decoded.append(message)
        }
        if decoded.count > limit { decoded = Array(decoded.suffix(limit)) }
        guard decoded != messages else { return nil }
        var previousByID: [String: TranscriptMessage] = [:]
        for message in messages {
            previousByID[message.id] = message
        }
        let changedIDs = decoded.filter { previousByID[$0.id] != nil && previousByID[$0.id] != $0 }.map(\.id)
        let increment = ChatListIncrement.between(previous: messages.map(\.id), current: decoded.map(\.id), changedIDs: changedIDs)
        messages = decoded
        return ConversationLiveUpdate(messages: decoded, increment: increment)
    }
}

/// 跟著事件日誌:先同步一次,之後每收到一個觸發就續讀,把有變化的列送出去。
public struct ConversationJournalFollower: Sendable {
    private let sync: ConversationReplicaSync
    private let path: String
    private let chatKey: String
    private let limit: Int

    public init(sync: ConversationReplicaSync, path: String, chatKey: String, limit: Int = .max) {
        self.limit = limit
        self.sync = sync
        self.path = path
        self.chatKey = chatKey
    }

    /// `triggers` 每來一次就續讀一次(例如對話紀錄追蹤收到新行);它結束或呼叫端不再讀時結束。
    public func updates(triggers: AsyncStream<Void>) -> AsyncThrowingStream<ConversationLiveUpdate, any Error> {
        let (updates, continuation) = AsyncThrowingStream<ConversationLiveUpdate, any Error>.makeStream()
        let sync = sync
        let path = path
        let chatKey = chatKey
        let limit = limit
        let following = Task {
            var rows = ConversationLiveRows(limit: limit)
            do {
                let initial = try await sync.sync(path: path, chatKey: chatKey)
                if let update = rows.apply(initial) { continuation.yield(update) }
                for await _ in triggers {
                    let replica = try await sync.sync(path: path, chatKey: chatKey)
                    if let update = rows.apply(replica) { continuation.yield(update) }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in following.cancel() }
        return updates
    }
}
