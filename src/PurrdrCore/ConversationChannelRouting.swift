import Foundation

/// 聊天操作改走另一條連線的包裝(`ChatRoutedHostConnection`):找聊天通道時看 `chat`。
package protocol ChatRoutingConnection: ForwardingHostConnection {
    var chat: any HostConnection { get }
}

/// 能一次讀多個聊天預覽的聊天通道(定位路徑後送 `conversation.previews`)。
package protocol ConversationPreviewReading: ConversationChannel {
    /// 每個請求一筆(讀不到的是沒有預覽的整段讀取,同舊的預覽讀取)。
    func conversationPreviewReadings(of requests: [PreviewRequest]) async throws -> [String: PreviewReading]
}

extension TranscriptReader {
    /// 這條連線的聊天通道;SSH 舊路徑等沒有時為 `nil`。
    package var conversation: (any ConversationPreviewReading)? { Self.conversationChannel(of: connection) }

    private static func conversationChannel(of connection: any HostConnection) -> (any ConversationPreviewReading)? {
        if let channel = connection as? any ConversationPreviewReading { return channel }
        if let routed = connection as? any ChatRoutingConnection { return conversationChannel(of: routed.chat) }
        if let forwarding = connection as? any ForwardingHostConnection { return conversationChannel(of: forwarding.base) }
        return nil
    }
}
