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
           let from = origin["from"] as? String, let body = origin["body"] as? String, let report = handBackReport(in: body) {
            return [.handBack(from: from, report: report)]
        }
        for text in texts(in: object) {
            parts += taskNotifications(in: text).map(TranscriptPart.taskNotification)
            for match in text.matches(of: /<agent-message from="([^"]+)">([\s\S]*?)<\/agent-message>/) {
                if let report = handBackReport(in: String(match.output.2)) {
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


// MARK: - 委派結果(測試替身扮演主機,purrdr.host#343)

/// 主機端把委派工具的結果文字解成 `delegation`;app 不做這件事。**這是測試替身,不進出貨 target**,
/// 與主機服務的一致性由共用案例(`JournalMessageDecoderTests.hostStandInMatchesSharedCases`)守住。
extension HostSideClaudeTranscript {
    /// 依呼叫 id 對到工具名(Agent／Task／Workflow 的 `delegation` 呼叫片段、SendMessage 的一般呼叫),
    /// 替委派工具的 `toolResult` 補上 `delegation`;其他工具不帶。要整批訊息才知道工具名,所以是整批後處理。
    public static func withDelegationResults(_ messages: [TranscriptMessage]) -> [TranscriptMessage] {
        enum Tool { case subagent, workflow, sendMessage }
        var tools: [String: Tool] = [:]
        for part in messages.flatMap(\.parts) {
            switch part {
            case .delegation(let call):
                if let id = call.callID { tools[id] = call.kind == .workflow ? .workflow : .subagent }
            case .toolCall(let id?, let name, _, _, _) where name == "SendMessage":
                tools[id] = .sendMessage
            default:
                break
            }
        }
        return HostSideDisplayFields.apply(to: messages).map { message in
            var message = message
            message.parts = message.parts.map { part in
                guard case .toolResult(let callID?, let text, let isError, let source, let question, _) = part,
                      let tool = tools[callID] else { return part }
                let result: DelegationResult
                switch tool {
                case .subagent: result = subagentResult(text: text, isError: isError)
                case .workflow: result = workflowResult(text: text, isError: isError)
                case .sendMessage: result = sendMessageResult(text: text)
                }
                return .toolResult(callID: callID, text: text, isError: isError, source: source, question: question, delegation: result)
            }
            return message
        }
    }

    private static func agentID(in text: String) -> String? {
        text.firstMatch(of: /agentId:\s*([A-Za-z0-9_-]+)/).map { String($0.output.1) }
    }

    private static func subagentResult(text: String, isError: Bool) -> DelegationResult {
        if !isError, text.hasPrefix("Async agent launched") {
            guard let id = agentID(in: text) else { return DelegationResult(outcome: .unknown) }
            return DelegationResult(outcome: .asyncLaunched, agentID: id)
        }
        return completed(text: text)
    }

    private static func workflowResult(text: String, isError: Bool) -> DelegationResult {
        if !isError, text.hasPrefix("Workflow launched") {
            guard let run = text.firstMatch(of: /Run ID:\s*(wf_[A-Za-z0-9_-]+)/).map({ String($0.output.1) }) else {
                return DelegationResult(outcome: .unknown)
            }
            return DelegationResult(outcome: .workflowLaunched, runID: run)
        }
        return completed(text: text)
    }

    private static func sendMessageResult(text: String) -> DelegationResult {
        guard let id = text.firstMatch(of: /"resumedAgentId"\s*:\s*"([A-Za-z0-9_-]+)"/).map({ String($0.output.1) }) else {
            return DelegationResult(outcome: .unknown)
        }
        return DelegationResult(outcome: .resumed, resumedAgentID: id)
    }

    private static func completed(text: String) -> DelegationResult {
        let report = report(in: text)
        guard !report.isEmpty else { return DelegationResult(outcome: .unknown) }
        func number(_ block: String, _ key: String) -> Int? {
            guard let regex = try? NSRegularExpression(pattern: key + #"\s*:\s*(\d+)"#),
                  let match = regex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                  let range = Range(match.range(at: 1), in: block) else { return nil }
            return Int(block[range])
        }
        var tokens: Int?, toolUses: Int?, durationMs: Int?
        if let block = (text.firstMatch(of: /<usage>([\s\S]*?)<\/usage>/)?.output.1).map(String.init) {
            tokens = number(block, "subagent_tokens") ?? number(block, "total_tokens")
            toolUses = number(block, "tool_uses")
            durationMs = number(block, "duration_ms")
        }
        return DelegationResult(outcome: .completed, agentID: agentID(in: text), tokens: tokens, toolUses: toolUses, durationMs: durationMs, report: report)
    }

    /// 前景結果的報告:hand-back 框取報告;否則去掉尾端的 `agentId:` 行與 `<usage>` 區塊。
    private static func report(in text: String) -> String {
        if let report = handBackReport(in: text) { return report }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let usage = lines.lastIndex(where: { $0.hasPrefix("<usage>") }) { lines.removeSubrange(usage...) }
        if lines.last?.hasPrefix("agentId:") == true { lines.removeLast() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Hand-back 報告：「The report follows:」之後、每行去掉兩格縮排的文字;遇到沒有縮排的行(`agentId: …`、`<usage>`)停止。
    static func handBackReport(in text: String) -> String? {
        guard let marker = text.range(of: "The report follows:") else { return nil }
        var lines: [String] = []
        for line in text[marker.upperBound...].split(separator: "\n", omittingEmptySubsequences: false).dropFirst() {
            if line.hasPrefix("  ") {
                lines.append(String(line.dropFirst(2)))
            } else if line.allSatisfy(\.isWhitespace) {
                lines.append("")
            } else {
                break
            }
        }
        while lines.last?.isBlank == true { lines.removeLast() }
        while lines.first?.isBlank == true { lines.removeFirst() }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
