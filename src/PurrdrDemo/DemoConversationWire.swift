import Foundation
import PurrdrCore

/// Demo 主機的聊天通道回應:示範對話本來就是已解析的訊息(`DemoTranscripts`),這裡只換成 `conversation.*` 的結果
/// (真主機由主機服務算,app 不解析對話紀錄,ADR-0024、#819)。
enum DemoConversationWire {
    /// 預覽:最後一則可讀訊息的文字與時間;版本是訊息數,與帶來的相同就沒變。
    static func preview(key: String, messages: [TranscriptMessage], knownVersion: String?) -> HostServiceProtocol.ConversationPreview {
        let version = "demo:\(messages.count)"
        if knownVersion == version { return .init(key: key, change: .unchanged, version: version) }
        guard let preview = Conversation.preview(of: messages) else { return .init(key: key, change: .whole, version: version) }
        return .init(
            key: key, change: .whole, version: version, text: preview.text, date: preview.date.map(ConversationTimestamp.string(from:)),
            isFromUser: preview.isFromUser)
    }

    /// 離開期間:`since` 之後(含 `until` 以前)Agent 回覆過的輪數與工作分鐘。
    static func away(messages: [TranscriptMessage], since: Date, until: Date?) -> (turns: Int, workMinutes: Int) {
        var turns = 0
        var seconds: TimeInterval = 0
        var dates: [Date] = []
        var hasReply = false
        func closeTurn() {
            if hasReply {
                turns += 1
                if let first = dates.min(), let last = dates.max() { seconds += last.timeIntervalSince(first) }
            }
            dates = []
            hasReply = false
        }
        for message in messages {
            guard let date = message.date, date > since, until.map({ date <= $0 }) ?? true else { continue }
            if message.role == .user { closeTurn() }
            dates.append(date)
            if message.role == .assistant, message.parts.contains(where: { if case .text = $0 { true } else { false } }) { hasReply = true }
        }
        closeTurn()
        return (turns, Int((seconds / 60).rounded()))
    }

    /// 父對話裡的委派訊息(JSON 文字):委派呼叫、工具結果與任務通知。
    static func delegationMessages(messages: [TranscriptMessage]) -> [String] {
        messages.compactMap { message in
            let parts = message.parts.filter(isDelegationPart(_:))
            guard !parts.isEmpty else { return nil }
            return ConversationMessageEncoder.encode(
                TranscriptMessage(id: message.id, role: message.role, date: message.date, isSidechain: message.isSidechain, parts: parts))
        }
    }

    private static func isDelegationPart(_ part: TranscriptPart) -> Bool {
        switch part {
        case .delegation, .toolResult, .taskNotification, .handBack: true
        default: false
        }
    }

    // MARK: - 對話頁

    /// 位置標記(只在 Demo 內部用):已讀到第幾則。
    private static func marker(at count: Int) -> String { "demo:\(count)" }

    private static func count(in cursor: String?) -> Int? {
        guard let cursor, cursor.hasPrefix("demo:") else { return nil }
        return Int(cursor.dropFirst("demo:".count))
    }

    /// `conversation.open` 的頁:沒有(或對不上的)游標是最後 `limit` 則的快照,有游標是之後新增的訊息。
    static func openPage(
        messages: [TranscriptMessage], metadata: TranscriptMetadata, limit: Int, cursor: String?
    ) -> HostServiceProtocol.ConversationPage {
        if let consumed = count(in: cursor), consumed >= 0, consumed <= messages.count {
            return page(reset: false, messages: Array(messages[consumed...]), total: messages.count, olderStart: 0, metadata: metadata)
        }
        let start = max(0, messages.count - max(limit, 1))
        return page(reset: true, messages: Array(messages[start...]), total: messages.count, olderStart: start, metadata: metadata)
    }

    /// `conversation.older` 的頁:游標之前的 `limit` 則;游標看不懂回 `nil`。
    static func olderPage(messages: [TranscriptMessage], cursor: String, limit: Int) -> HostServiceProtocol.ConversationPage? {
        guard let end = count(in: cursor), end > 0, end <= messages.count else { return nil }
        let start = max(0, end - max(limit, 1))
        return HostServiceProtocol.ConversationPage(
            reset: false, messages: messages[start..<end].map(ConversationMessageEncoder.encode), olderCursor: start > 0 ? marker(at: start) : nil)
    }

    private static func page(
        reset: Bool, messages: [TranscriptMessage], total: Int, olderStart: Int, metadata: TranscriptMetadata
    ) -> HostServiceProtocol.ConversationPage {
        let encoded = messages.map(ConversationMessageEncoder.encode)
        var page = HostServiceProtocol.ConversationPage(
            reset: reset, messages: encoded, cursor: marker(at: total), olderCursor: olderStart > 0 ? marker(at: olderStart) : nil)
        guard reset || !encoded.isEmpty else { return page }
        page.metadata = HostServiceProtocol.ConversationMetadata(model: metadata.model, effort: metadata.effort)
        let context = metadata.contextTokens.map {
            HostServiceProtocol.TranscriptContext(tokens: $0, limit: ContextWindowCatalog.limit(forModel: metadata.model, tokens: $0))
        }
        page.progress = HostServiceProtocol.ConversationProgress(context: context, permissionMode: metadata.permissionMode)
        return page
    }
}
