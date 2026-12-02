import Foundation

/// 聊天列表一次更新:新的訊息列與相對上一版的有序增量。
public struct ConversationLiveUpdate: Sendable, Equatable {
    public var messages: [TranscriptMessage]
    public var increment: ChatListIncrement
}

/// 事件日誌副本換成聊天列(串流即時部分,#762):同 id 只有一列,更正就地取代、列身分不變。
public struct ConversationLiveRows: Sendable, Equatable {
    public private(set) var messages: [TranscriptMessage] = []

    public init() {}

    /// 以最新的副本重算列;回傳相對上一版的增量,沒有變化時是 `nil`。
    public mutating func apply(_ replica: ConversationReplica) -> ConversationLiveUpdate? { nil }
}

/// 跟著事件日誌:先同步一次,之後每收到一個觸發就續讀,把有變化的列送出去。
public struct ConversationJournalFollower: Sendable {
    public init(sync: ConversationReplicaSync, path: String, chatKey: String) {}

    /// `triggers` 每來一次就續讀一次(例如對話紀錄追蹤收到新行);它結束或呼叫端不再讀時結束。
    public func updates(triggers: AsyncStream<Void>) -> AsyncThrowingStream<ConversationLiveUpdate, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
