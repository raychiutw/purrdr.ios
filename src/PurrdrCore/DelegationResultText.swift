import Foundation

/// 工具結果文字中的委派資訊(給 `Conversation` 判斷卡片狀態用)。
package enum DelegationResultText {
    /// 「Async agent launched…agentId: X」→ X。
    static func asyncAgentID(in text: String) -> String? {
        guard text.hasPrefix("Async agent launched") else { return nil }
        return agentID(in: text)
    }

    /// 「Workflow launched…Run ID: wf_…」→ run id。
    static func workflowRunID(in text: String) -> String? {
        guard text.hasPrefix("Workflow launched") else { return nil }
        return text.firstMatch(of: /Run ID:\s*(wf_[A-Za-z0-9_-]+)/).map { String($0.output.1) }
    }

    static func agentID(in text: String) -> String? {
        text.firstMatch(of: /agentId:\s*([A-Za-z0-9_-]+)/).map { String($0.output.1) }
    }

    /// `SendMessage` 的結果 `{"resumedAgentId":"X",…}` → X。
    static func resumedAgentID(in text: String) -> String? {
        text.firstMatch(of: /"resumedAgentId"\s*:\s*"([A-Za-z0-9_-]+)"/).map { String($0.output.1) }
    }

    /// 前景結果尾端的 `<usage>subagent_tokens: N\ntool_uses: N\nduration_ms: N</usage>`。
    static func usage(in text: String) -> (tokens: Int?, toolUses: Int?) {
        guard let block = (text.firstMatch(of: /<usage>([\s\S]*?)<\/usage>/)?.output.1).map(String.init) else { return (nil, nil) }
        func number(_ key: String) -> Int? {
            guard let regex = try? NSRegularExpression(pattern: key + #"\s*:\s*(\d+)"#),
                  let match = regex.firstMatch(in: block, range: NSRange(block.startIndex..., in: block)),
                  let range = Range(match.range(at: 1), in: block) else { return nil }
            return Int(block[range])
        }
        return (number("subagent_tokens") ?? number("total_tokens"), number("tool_uses"))
    }

    /// 前景結果顯示的報告:hand-back 框取報告;否則去掉尾端的 `agentId:` 行與 `<usage>` 區塊。
    static func report(in text: String) -> String {
        if let report = handBackReport(in: text) { return report }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let usage = lines.lastIndex(where: { $0.hasPrefix("<usage>") }) { lines.removeSubrange(usage...) }
        if lines.last?.hasPrefix("agentId:") == true { lines.removeLast() }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Hand-back 報告：「The report follows:」之後、每行去掉兩格縮排的文字;遇到沒有縮排的行(`agentId: …`、`<usage>`)停止。
    package static func handBackReport(in text: String) -> String? {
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
