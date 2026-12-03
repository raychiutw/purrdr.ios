import Foundation
import PurrdrCore

/// 測試替身用:Claude Code 對話紀錄行(fixture)換成主機服務算好的 metadata 與進度。
/// 這是測試替身扮演主機的部分,不是 app 的解析路徑:app 不解析對話紀錄(ADR-0024)。
enum ConversationFixturePages {
    static func messages(in lines: [String]) -> [TranscriptMessage] {
        var seen = Set<String>()
        return lines.flatMap { HostSideClaudeTranscript.messages(in: $0) }.filter { seen.insert($0.id).inserted }
    }

    static func metadata(lines: [String]) -> HostServiceProtocol.ConversationMetadata {
        let latest = TranscriptMetadata.latest(in: lines)
        return HostServiceProtocol.ConversationMetadata(model: latest.model, effort: latest.effort)
    }

    /// context、待辦、權限模式與看過的權限模式。
    static func progress(lines: [String]) -> HostServiceProtocol.ConversationProgress {
        let latest = TranscriptMetadata.latest(in: lines)
        let context = latest.contextTokens.map {
            HostServiceProtocol.TranscriptContext(tokens: $0, limit: ContextWindowCatalog.limit(forModel: latest.model, tokens: $0))
        }
        var observed: [String] = []
        for line in lines where line.contains("\"permissionMode\"") {
            var scratch = TranscriptMetadata()
            scratch.update(with: line)
            if let mode = scratch.permissionMode, !observed.contains(mode) { observed.append(mode) }
        }
        return HostServiceProtocol.ConversationProgress(
            context: context, todos: latestTodos(in: lines), permissionMode: latest.permissionMode, observedPermissionModes: observed)
    }

    private static func latestTodos(in lines: [String]) -> [HostServiceProtocol.ConversationTodo]? {
        var todos: [HostServiceProtocol.ConversationTodo]?
        for line in lines where line.contains("TodoWrite") {
            guard let data = line.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  object["isSidechain"] as? Bool != true else { continue }
            let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            for block in content where block["type"] as? String == "tool_use" && block["name"] as? String == "TodoWrite" {
                let items = (block["input"] as? [String: Any])?["todos"] as? [[String: Any]] ?? []
                todos = items.compactMap { item in
                    guard let text = item["content"] as? String, let status = item["status"] as? String else { return nil }
                    return HostServiceProtocol.ConversationTodo(text: text, status: status)
                }
            }
        }
        return todos
    }
}
