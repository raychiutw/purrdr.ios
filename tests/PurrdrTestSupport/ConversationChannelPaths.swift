import PurrdrCore

/// 測試用的簡寫:以對話紀錄路徑呼叫聊天通道。
extension ConversationChannel {
    public func openConversation(path: String, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
        try await openConversation(.transcript(path: path), limit: limit, maxBytes: maxBytes, cursor: cursor)
    }

    public func readOlderConversation(path: String, cursor: String, limit: Int, maxBytes: Int?) async throws -> HostServiceProtocol.ConversationPage {
        try await readOlderConversation(.transcript(path: path), cursor: cursor, limit: limit, maxBytes: maxBytes)
    }
}
