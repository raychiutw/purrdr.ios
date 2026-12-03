import Foundation
import PurrdrCore

/// Demo 主機的聊天通道回應:把示範對話紀錄算成 `conversation.*` 的結果(真主機由主機服務算)。
enum DemoConversationWire {
    /// 預覽:最後一則可讀訊息的文字與時間;版本是位元組數,與帶來的相同就沒變。
    static func preview(key: String, lines: [String], knownVersion: String?) -> HostServiceProtocol.ConversationPreview {
        let version = "demo:\(lines.reduce(0) { $0 + $1.utf8.count + 1 })"
        if knownVersion == version { return .init(key: key, change: .unchanged, version: version) }
        let messages = lines.flatMap(ClaudeTranscriptParser.messages(in:))
        guard let preview = Conversation.preview(of: messages) else { return .init(key: key, change: .whole, version: version) }
        return .init(
            key: key, change: .whole, version: version, text: preview.text, date: preview.date.map(ConversationTimestamp.string(from:)),
            isFromUser: preview.isFromUser)
    }

    /// 離開期間:`since` 之後(含 `until` 以前)Agent 回覆過的輪數與工作分鐘。
    static func away(lines: [String], since: Date, until: Date?) -> (turns: Int, workMinutes: Int) {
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
        for message in lines.flatMap(ClaudeTranscriptParser.messages(in:)) {
            guard let date = message.date, date > since, until.map({ date <= $0 }) ?? true else { continue }
            if message.role == .user { closeTurn() }
            dates.append(date)
            if message.role == .assistant, message.parts.contains(where: { if case .text = $0 { true } else { false } }) { hasReply = true }
        }
        closeTurn()
        return (turns, Int((seconds / 60).rounded()))
    }

    /// 父紀錄裡的委派訊息(JSON 文字):委派呼叫、工具結果與任務通知。
    static func delegationMessages(lines: [String]) -> [String] {
        lines.flatMap(ClaudeTranscriptParser.messages(in:)).compactMap { message in
            let parts = message.parts.compactMap(wire(of:))
            guard !parts.isEmpty else { return nil }
            var object: [String: Any] = ["id": message.id, "role": message.role.rawValue, "isSidechain": message.isSidechain, "parts": parts]
            if let date = message.date { object["date"] = ConversationTimestamp.string(from: date) }
            return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    private static func wire(of part: TranscriptPart) -> [String: Any]? {
        switch part {
        case .delegation(let call):
            var object: [String: Any] = ["type": "delegation", "kind": call.kind.rawValue, "isBackground": call.isBackground]
            object["callId"] = call.callID
            object["title"] = call.title
            object["detail"] = call.detail
            object["agentType"] = call.agentType
            object["model"] = call.model
            return object
        case .toolResult(let callID, let text, let isError):
            var object: [String: Any] = ["type": "toolResult", "text": text, "isError": isError]
            object["callId"] = callID
            return object
        case .taskNotification(let notification):
            var object: [String: Any] = ["type": "taskNotification", "status": notification.status]
            object["taskId"] = notification.taskID
            object["callId"] = notification.callID
            object["summary"] = notification.summary
            object["result"] = notification.result
            object["tokens"] = notification.tokens
            object["toolUses"] = notification.toolUses
            object["durationMs"] = notification.durationMs
            return object
        case .handBack(let from, let report):
            return ["type": "handBack", "from": from, "report": report]
        default:
            return nil
        }
    }
}
