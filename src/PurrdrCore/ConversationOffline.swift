import Foundation

/// 離線時從副本讀到的對話:訊息列與最後更新時間。
public struct OfflineConversation: Sendable, Equatable {
    public var messages: [TranscriptMessage]
    public var updatedAt: Date?

    public init(messages: [TranscriptMessage], updatedAt: Date?) {
        self.messages = messages
        self.updatedAt = updatedAt
    }

    /// 從存放處讀這個聊天的副本(只留最後 `limit` 則);沒有或壞掉回 `nil`。
    public static func read(store: any ConversationReplicaStore, scope: String, chatKey: String, limit: Int = .max) -> OfflineConversation? {
        guard let replica = store.load(scope: scope, chatKey: chatKey) else { return nil }
        var rows = ConversationLiveRows(limit: limit)
        _ = rows.apply(replica)
        return OfflineConversation(messages: rows.messages, updatedAt: replica.updatedAt)
    }
}

/// 在已載入的訊息裡搜尋文字(只看使用者看得到的文字與系統註記)。
public enum ConversationSearch {
    public struct Match: Sendable, Equatable, Identifiable {
        public var id: String { messageID }
        public var messageID: String
        public var role: TranscriptMessage.Role
        /// 命中處前後的一小段文字。
        public var snippet: String
    }

    private static let snippetBefore = 30
    private static let snippetLength = 100

    /// 依對話順序回傳命中的訊息,每則一筆;空白查詢沒有結果。
    public static func matches(query: String, in messages: [TranscriptMessage]) -> [Match] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var found: [Match] = []
        for message in messages {
            let body = searchableText(of: message)
            guard let range = body.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            found.append(Match(messageID: message.id, role: message.role, snippet: snippet(in: body, around: range)))
        }
        return found
    }

    private static func searchableText(of message: TranscriptMessage) -> String {
        message.parts.compactMap { part -> String? in
            switch part {
            case .text(let text), .note(let text): text
            default: nil
            }
        }.joined(separator: "\n")
    }

    private static func snippet(in body: String, around range: Range<String.Index>) -> String {
        let flattened = body.replacingOccurrences(of: "\n", with: " ")
        let start = flattened.index(range.lowerBound, offsetBy: 0)
        let before = min(snippetBefore, flattened.distance(from: flattened.startIndex, to: start))
        let from = flattened.index(start, offsetBy: -before)
        let to = flattened.index(from, offsetBy: snippetLength, limitedBy: flattened.endIndex) ?? flattened.endIndex
        let head = from > flattened.startIndex ? "…" : ""
        let tail = to < flattened.endIndex ? "…" : ""
        return head + flattened[from..<to] + tail
    }
}
