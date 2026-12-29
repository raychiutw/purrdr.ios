import Foundation

/// 主機服務訊息 JSON(格式見 protocol/claude-transcript-cases.json 的 messageFormat)換成 `TranscriptMessage`;共用案例一致性測試用。
public enum JournalMessageDecoder {
    /// 看不懂(不是物件、沒有 id 或 role)回 `nil`。認不得的片段保留原文成註記,不丟掉。
    public static func decode(_ json: String) -> TranscriptMessage? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let id = object["id"] as? String, !id.isEmpty,
              let roleName = object["role"] as? String, let role = TranscriptMessage.Role(rawValue: roleName)
        else { return nil }
        let date = (object["date"] as? String).flatMap(TranscriptJSON.date)
        let parts = (object["parts"] as? [[String: Any]] ?? []).map(part(from:))
        return TranscriptMessage(id: id, role: role, date: date, isSidechain: object["isSidechain"] as? Bool ?? false, parts: parts,
                                 uploads: UploadList.decode(from: object))
    }

    private static func part(from object: [String: Any]) -> TranscriptPart {
        let text = object["text"] as? String
        switch object["type"] as? String {
        case "text": return .text(text ?? "")
        case "thinking": return .thinking(text ?? "")
        case "note": return .note(text ?? "")
        case "toolCall":
            if let name = object["name"] as? String {
                return .toolCall(id: object["id"] as? String, name: name, input: object["input"] as? String ?? "", path: object["path"] as? String,
                                 displayName: (object["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            }
        case "toolResult":
            // 截斷的結果才帶來源(truncated 與 source 同時有才算,#901)。
            let source = (object["truncated"] as? Bool == true ? object["source"] as? String : nil).flatMap { $0.isEmpty ? nil : $0 }
            return .toolResult(callID: object["callId"] as? String, text: text ?? "", isError: object["isError"] as? Bool ?? false, source: source,
                               question: QuestionResult.decode(from: object), delegation: DelegationResult.decode(from: object))
        case "skill":
            if let name = object["name"] as? String { return .skill(name: name) }
        case "interruption":
            if let kind = (object["kind"] as? String).flatMap(InterruptionKind.init(rawValue:)) { return .interruption(kind) }
        case "images":
            return .images(object["count"] as? Int ?? 0)
        case "handBack":
            return .handBack(from: object["from"] as? String ?? "", report: object["report"] as? String ?? "")
        case "shellInput":
            return .shellInput(object["command"] as? String ?? "")
        case "shellOutput":
            return .shellOutput(ShellOutput(
                stdout: object["stdout"] as? String ?? "", stderr: object["stderr"] as? String ?? "",
                isTruncated: object["isTruncated"] as? Bool ?? false))
        case "delegation":
            if let kind = (object["kind"] as? String).flatMap(DelegationCall.Kind.init(rawValue:)) {
                return .delegation(DelegationCall(
                    kind: kind, callID: object["callId"] as? String, title: object["title"] as? String, detail: object["detail"] as? String,
                    agentType: object["agentType"] as? String, model: object["model"] as? String,
                    modelDisplay: object["modelDisplay"] as? String,
                    isBackground: object["isBackground"] as? Bool ?? false))
            }
        case "taskNotification":
            if let status = object["status"] as? String {
                return .taskNotification(TaskNotification(
                    taskID: object["taskId"] as? String, callID: object["callId"] as? String, status: status,
                    summary: object["summary"] as? String, result: object["result"] as? String, tokens: object["tokens"] as? Int,
                    toolUses: object["toolUses"] as? Int, durationMs: object["durationMs"] as? Int))
            }
        case "agentFile":
            if let reference = agentFile(object) { return .agentFile(reference) }
        case "agentMessages":
            // 看不懂的方向或沒有任何一封:照認不得的片段保留原文。
            if let direction = (object["direction"] as? String).flatMap(AgentMessages.Direction.init(rawValue:)) {
                let items = (object["items"] as? [[String: Any]] ?? []).map {
                    AgentMail(
                        name: ($0["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }, subject: $0["subject"] as? String, body: $0["body"] as? String ?? "")
                }
                if !items.isEmpty { return .agentMessages(AgentMessages(direction: direction, items: items)) }
            }
        case "quiet":
            return .quiet
        case "unrecognized":
            if let raw = object["raw"] as? String { return .note(raw) }
        default:
            break
        }
        return .note(rawText(of: object))
    }

    private static func agentFile(_ object: [String: Any]) -> AgentFileReference? {
        guard let origin = (object["origin"] as? String).flatMap(AgentFileReference.Origin.init(rawValue:)), let path = object["path"] as? String
        else { return nil }
        var pixelSize: ImagePixelSize?
        if let size = object["pixelSize"] as? [String: Any], let width = size["width"] as? Int, let height = size["height"] as? Int {
            pixelSize = ImagePixelSize(width: width, height: height)
        }
        return AgentFileReference(
            origin: origin, path: path, snapshot: (object["snapshot"] as? [String: Any]).flatMap(snapshot), byteCount: object["byteCount"] as? Int,
            mediaType: object["mediaType"] as? String, pixelSize: pixelSize)
    }

    private static func snapshot(_ object: [String: Any]) -> AgentFileSnapshot? {
        switch object["kind"] as? String {
        case "content":
            return .content(object["text"] as? String ?? "", isTruncated: object["isTruncated"] as? Bool ?? false)
        case "edit":
            let hunks = (object["hunks"] as? [[String: Any]] ?? []).map { hunk in
                AgentFileHunk(
                    oldStart: hunk["oldStart"] as? Int ?? 0, oldLines: hunk["oldLines"] as? Int ?? 0, newStart: hunk["newStart"] as? Int ?? 0,
                    newLines: hunk["newLines"] as? Int ?? 0, lines: hunk["lines"] as? [String] ?? [])
            }
            return .edit(AgentFileEdit(
                hunks: hunks, addedLines: object["addedLines"] as? Int ?? 0, removedLines: object["removedLines"] as? Int ?? 0,
                isTruncated: object["isTruncated"] as? Bool ?? false))
        default:
            return nil
        }
    }

    private static func rawText(of object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
