import Foundation

/// `TranscriptMessage` 換成主機服務訊息 JSON(格式見 protocol/claude-transcript-cases.json 的 messageFormat);
/// 與 `JournalMessageDecoder` 互為反向。真主機由主機服務算,這裡給 Demo 主機與測試替身扮演主機用。
public enum ConversationMessageEncoder {
    public static func encode(_ message: TranscriptMessage) -> String {
        var object: [String: Any] = [
            "id": message.id, "role": message.role.rawValue, "isSidechain": message.isSidechain,
            "parts": message.parts.map(part(_:)),
        ]
        if let uploads = message.uploads { object["uploads"] = uploads.wireObject }
        if let date = message.date { object["date"] = ConversationTimestamp.string(from: date) }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func part(_ part: TranscriptPart) -> [String: Any] {
        switch part {
        case .text(let text):
            return ["type": "text", "text": text]
        case .thinking(let text):
            return ["type": "thinking", "text": text]
        case .note(let text):
            return ["type": "note", "text": text]
        case .toolCall(let id, let name, let input, let path, let displayName):
            var object: [String: Any] = ["type": "toolCall", "name": name, "input": input]
            object["displayName"] = displayName
            object["id"] = id
            object["path"] = path
            return object
        case .toolResult(let callID, let text, let isError, let source, let question, let delegation):
            var object: [String: Any] = ["type": "toolResult", "text": text, "isError": isError]
            object["callId"] = callID
            if let source {
                object["truncated"] = true
                object["source"] = source
            }
            if let delegation { object["delegation"] = delegation.wireObject }
            if let question {
                object["outcome"] = question.outcome.rawValue
                object["answers"] = question.answers.map { answer in
                    var item: [String: Any] = ["question": answer.question, "selected": answer.selected]
                    item["custom"] = answer.custom
                    return item
                }
            }
            return object
        case .skill(let name):
            return ["type": "skill", "name": name]
        case .interruption(let kind):
            return ["type": "interruption", "kind": kind.rawValue]
        case .images(let count):
            return ["type": "images", "count": count]
        case .handBack(let from, let report):
            return ["type": "handBack", "from": from, "report": report]
        case .shellInput(let command):
            return ["type": "shellInput", "command": command]
        case .shellOutput(let output):
            return ["type": "shellOutput", "stdout": output.stdout, "stderr": output.stderr, "isTruncated": output.isTruncated]
        case .delegation(let call):
            var object: [String: Any] = ["type": "delegation", "kind": call.kind.rawValue, "isBackground": call.isBackground]
            object["callId"] = call.callID
            object["title"] = call.title
            object["detail"] = call.detail
            object["agentType"] = call.agentType
            object["model"] = call.model
            object["modelDisplay"] = call.modelDisplay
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
        case .agentFile(let reference):
            return agentFile(reference)
        case .agentMessages(let messages):
            let items = messages.items.map { mail -> [String: Any] in
                var item: [String: Any] = ["body": mail.body]
                item["name"] = mail.name
                item["subject"] = mail.subject
                return item
            }
            return ["type": "agentMessages", "direction": messages.direction.rawValue, "items": items]
        case .quiet:
            return ["type": "quiet"]
        }
    }

    private static func agentFile(_ reference: AgentFileReference) -> [String: Any] {
        var object: [String: Any] = ["type": "agentFile", "origin": reference.origin.rawValue, "path": reference.path]
        object["byteCount"] = reference.byteCount
        object["mediaType"] = reference.mediaType
        if let size = reference.pixelSize { object["pixelSize"] = ["width": size.width, "height": size.height] }
        switch reference.snapshot {
        case .content(let text, let isTruncated):
            object["snapshot"] = ["kind": "content", "text": text, "isTruncated": isTruncated] as [String: Any]
        case .edit(let edit):
            let hunks = edit.hunks.map { hunk -> [String: Any] in
                ["oldStart": hunk.oldStart, "oldLines": hunk.oldLines, "newStart": hunk.newStart, "newLines": hunk.newLines, "lines": hunk.lines]
            }
            object["snapshot"] = [
                "kind": "edit", "hunks": hunks, "addedLines": edit.addedLines, "removedLines": edit.removedLines,
                "isTruncated": edit.isTruncated,
            ] as [String: Any]
        case nil:
            break
        }
        return object
    }
}
