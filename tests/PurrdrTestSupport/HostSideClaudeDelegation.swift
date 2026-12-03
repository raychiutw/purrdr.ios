import Foundation
import PurrdrCore

/// Claude Code 對話紀錄中委派(subagent、workflow)相關的解析(行為規格 F10、§4.6)。
///
/// 格式是 Claude Code 的內部格式。樣本取自 2.1.317–2.1.325 的真實對話紀錄:
/// - 背景 agent 的啟動結果以「Async agent launched」開頭，含 `agentId: <id>`;workflow 以「Workflow launched」開頭，含 `Run ID: wf_…`。
/// - 前景 agent 的結果是 hand-back 框:「[Subagent hand-back] … The report follows:」之後每行縮排兩格的報告，
///   接著 `agentId: …` 與 `<usage>subagent_tokens: N\ntool_uses: N\nduration_ms: N</usage>`。
/// - 任務通知:`<task-notification><task-id>…<tool-use-id>…<status>…<summary>…<result>…<usage>…</task-notification>`;
///   續跑後的通知可能只有 task-id。
extension HostSideClaudeTranscript {
    // MARK: - 呼叫

    static func delegationCall(name: String, id: String?, input: [String: Any]) -> DelegationCall? {
        switch name {
        case "Agent", "Task":
            let description = (input["description"] as? String).flatMap { $0.isBlank ? nil : $0 }
            let background = input["run_in_background"] as? Bool == true || (input["run_in_background"] as? String)?.lowercased() == "true"
            return DelegationCall(
                kind: .subagent, callID: id, title: description,
                agentType: (input["subagent_type"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                model: (input["model"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                isBackground: background
            )
        case "Workflow":
            let meta = (input["script"] as? String).flatMap(workflowMeta(inScript:))
            let pathName = (input["scriptPath"] as? String ?? input["script_path"] as? String).flatMap(workflowName(fromScriptPath:))
            return DelegationCall(kind: .workflow, callID: id, title: meta?.name ?? pathName, detail: meta?.description, isBackground: true)
        default:
            return nil
        }
    }

    /// 腳本中的 `meta = { name: '…', description: '…' }`(寬鬆比對：單雙反引號都接受)。
    static func workflowMeta(inScript script: String) -> (name: String?, description: String?)? {
        // 轉成 String:Android 的 Foundation 只有 String 版的 `Range(_:in:)`,Substring 編譯不過。
        guard let block = (script.firstMatch(of: /meta\s*=\s*\{([\s\S]*?)\}/)?.output.1).map(String.init) else { return nil }
        func field(_ key: String) -> String? {
            let pattern = key + #"\s*:\s*(['"`])((?:(?!\1)[\s\S])*)\1"#
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                  let range = Range(match.range(at: 2), in: block) else { return nil }
            let value = String(block[range])
            return value.isBlank ? nil : value
        }
        let name = field("name")
        let description = field("description")
        return name == nil && description == nil ? nil : (name, description)
    }

    /// `…/<name>-wf_<run>.js` → `<name>`。
    static func workflowName(fromScriptPath path: String) -> String? {
        guard let file = HostPathSyntax.lastComponent(path),
              let match = file.wholeMatch(of: /(.+)-wf_[A-Za-z0-9_-]+\.js/) else { return nil }
        return String(match.output.1)
    }

    // MARK: - 回報(只從 harness 行)

    /// Harness 行中的任務通知與 hand-back。
    static func delegationReports(_ object: [String: Any]) -> [TranscriptPart] {
        var parts: [TranscriptPart] = []
        if let origin = object["origin"] as? [String: Any], origin["kind"] as? String == "peer", origin["handback"] as? Bool == true,
           let from = origin["from"] as? String, let body = origin["body"] as? String, let report = DelegationResultText.handBackReport(in: body) {
            return [.handBack(from: from, report: report)]
        }
        for text in texts(in: object) {
            parts += taskNotifications(in: text).map(TranscriptPart.taskNotification)
            for match in text.matches(of: /<agent-message from="([^"]+)">([\s\S]*?)<\/agent-message>/) {
                if let report = DelegationResultText.handBackReport(in: String(match.output.2)) {
                    parts.append(.handBack(from: String(match.output.1), report: report))
                }
            }
        }
        return parts
    }

    /// 文字中的每個 `<task-notification>` 區塊。需要有 `status`,以及 `tool-use-id` 或 `task-id`
    /// (續跑之後的通知只有 task-id)。tokens 取 `subagent_tokens` 或 `total_tokens`。
    static func taskNotifications(in text: String) -> [TaskNotification] {
        text.matches(of: /<task-notification>([\s\S]*?)<\/task-notification>/).compactMap { match in
            let block = String(match.output.1)
            func element(_ tag: String) -> String? {
                guard let open = block.range(of: "<\(tag)>"),
                      let close = block.range(of: "</\(tag)>", range: open.upperBound..<block.endIndex) else { return nil }
                let value = block[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            guard let status = element("status") else { return nil }
            let callID = element("tool-use-id")
            let taskID = element("task-id")
            guard callID != nil || taskID != nil else { return nil }
            return TaskNotification(
                taskID: taskID, callID: callID, status: status, summary: element("summary"), result: element("result"),
                tokens: element("subagent_tokens").flatMap { Int($0) } ?? element("total_tokens").flatMap { Int($0) },
                toolUses: element("tool_uses").flatMap { Int($0) }, durationMs: element("duration_ms").flatMap { Int($0) }
            )
        }
    }
}
