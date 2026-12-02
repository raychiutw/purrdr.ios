import Foundation

/// 離線時從副本讀到的對話:訊息列與最後更新時間。
public struct OfflineConversation: Sendable, Equatable {
    public var messages: [TranscriptMessage]
    public var updatedAt: Date?

    /// 從存放處讀這個聊天的副本;沒有或壞掉回 `nil`。
    public static func read(store: any ConversationReplicaStore, scope: String, chatKey: String, limit: Int = .max) -> OfflineConversation? {
        nil
    }
}

/// 在已載入的訊息裡搜尋文字。
public enum ConversationSearch {
    public struct Match: Sendable, Equatable, Identifiable {
        public var id: String { messageID }
        public var messageID: String
        public var role: TranscriptMessage.Role
        public var snippet: String
    }

    public static func matches(query: String, in messages: [TranscriptMessage]) -> [Match] {
        []
    }
}
