import Foundation

/// 聊天通道的訊息(JSON 文字,格式見 claude-transcript-cases.json 的 messageFormat)中，判斷委派狀態要用的部分。
///
/// 只解 text、thinking、toolCall、toolResult、delegation、taskNotification、handBack;其他片段略過。
package enum DelegationMessageDecoder {
    package static func messages(from texts: [String]) -> [TranscriptMessage] {
        texts.compactMap(message(from:))
    }

    private static func message(from text: String) -> TranscriptMessage? {
        guard let object = ClaudeTranscriptParser.jsonObject(text), let id = object["id"] as? String,
              let role = (object["role"] as? String).flatMap(TranscriptMessage.Role.init(rawValue:)) else { return nil }
        let parts = (object["parts"] as? [[String: Any]] ?? []).compactMap(part(from:))
        return TranscriptMessage(
            id: id, role: role, date: (object["date"] as? String).flatMap(ConversationTimestamp.date(from:)),
            isSidechain: object["isSidechain"] as? Bool ?? false, parts: parts)
    }

    private static func part(from object: [String: Any]) -> TranscriptPart? {
        switch object["type"] as? String {
        case "text":
            return (object["text"] as? String).map(TranscriptPart.text)
        case "thinking":
            return (object["text"] as? String).map(TranscriptPart.thinking)
        case "toolCall":
            guard let name = object["name"] as? String else { return nil }
            return .toolCall(id: object["id"] as? String, name: name, input: object["input"] as? String ?? "", path: object["path"] as? String)
        case "toolResult":
            return .toolResult(callID: object["callId"] as? String, text: object["text"] as? String ?? "", isError: object["isError"] as? Bool ?? false)
        case "delegation":
            guard let kind = (object["kind"] as? String).flatMap(DelegationCall.Kind.init(rawValue:)) else { return nil }
            return .delegation(DelegationCall(
                kind: kind, callID: object["callId"] as? String, title: object["title"] as? String, detail: object["detail"] as? String,
                agentType: object["agentType"] as? String, model: object["model"] as? String, isBackground: object["isBackground"] as? Bool ?? false))
        case "taskNotification":
            guard let status = object["status"] as? String else { return nil }
            return .taskNotification(TaskNotification(
                taskID: object["taskId"] as? String, callID: object["callId"] as? String, status: status, summary: object["summary"] as? String,
                result: object["result"] as? String, tokens: object["tokens"] as? Int, toolUses: object["toolUses"] as? Int,
                durationMs: object["durationMs"] as? Int))
        case "handBack":
            guard let from = object["from"] as? String, let report = object["report"] as? String else { return nil }
            return .handBack(from: from, report: report)
        default:
            return nil
        }
    }
}
