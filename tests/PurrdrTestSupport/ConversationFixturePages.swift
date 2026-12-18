import Foundation
import PurrdrCore

/// 測試替身用:Claude Code 對話紀錄行(fixture)換成主機服務算好的 metadata 與進度。
/// 這是測試替身扮演主機的部分,不是 app 的解析路徑:app 不解析對話紀錄(ADR-0024)。
enum ConversationFixturePages {
    static func messages(in lines: [String]) -> [TranscriptMessage] {
        var seen = Set<String>()
        return HostSideClaudeTranscript.withDelegationResults(lines.flatMap { HostSideClaudeTranscript.messages(in: $0) }).filter { seen.insert($0.id).inserted }
    }

    static func metadata(lines: [String]) -> HostServiceProtocol.ConversationMetadata {
        Fold(lines: lines).metadata
    }

    /// context、待辦、權限模式與看過的權限模式。
    static func progress(lines: [String]) -> HostServiceProtocol.ConversationProgress {
        Fold(lines: lines).progress
    }

    /// metadata 與進度是「依序看過全部的行、較晚的覆蓋較早的」的折疊:新增的行接著折就好,
    /// 不必每則追加都從頭重讀整份(那會讓假連線的追加成本隨行數平方成長,#926)。
    struct Fold {
        private(set) var folded = 0
        private var latest = TranscriptMetadata()
        private var observed: [String] = []
        private var todos: [HostServiceProtocol.ConversationTodo]?

        init() {}

        init(lines: [String]) { add(lines[...]) }

        /// 還沒折進來的行(`lines` 是完整的行,前 `folded` 行已折過)。
        mutating func catchUp(to lines: [String]) {
            add(lines[min(folded, lines.count)...])
        }

        private mutating func add(_ added: ArraySlice<String>) {
            for line in added {
                latest.update(with: line)
                if line.contains("\"permissionMode\"") {
                    var scratch = TranscriptMetadata()
                    scratch.update(with: line)
                    if let mode = scratch.permissionMode, !observed.contains(mode) { observed.append(mode) }
                }
                if line.contains("TodoWrite"), let next = ConversationFixturePages.todos(in: line) { todos = next }
            }
            folded += added.count
        }

        var metadata: HostServiceProtocol.ConversationMetadata {
            HostServiceProtocol.ConversationMetadata(model: latest.model, effort: latest.effort)
        }

        var progress: HostServiceProtocol.ConversationProgress {
            let context = latest.contextTokens.map {
                HostServiceProtocol.TranscriptContext(tokens: $0, limit: ContextWindowCatalog.limit(forModel: latest.model, tokens: $0))
            }
            return HostServiceProtocol.ConversationProgress(
                context: context, todos: todos, permissionMode: latest.permissionMode, observedPermissionModes: observed)
        }
    }

    /// 一行裡最後一個 TodoWrite 的待辦(不是 TodoWrite、或是 sidechain 回 nil)。
    private static func todos(in line: String) -> [HostServiceProtocol.ConversationTodo]? {
        guard let data = line.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["isSidechain"] as? Bool != true else { return nil }
        var todos: [HostServiceProtocol.ConversationTodo]?
        let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        for block in content where block["type"] as? String == "tool_use" && block["name"] as? String == "TodoWrite" {
            let items = (block["input"] as? [String: Any])?["todos"] as? [[String: Any]] ?? []
            todos = items.compactMap { item in
                guard let text = item["content"] as? String, let status = item["status"] as? String else { return nil }
                return HostServiceProtocol.ConversationTodo(text: text, status: status)
            }
        }
        return todos
    }
}
