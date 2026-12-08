import Foundation

/// 終端機畫面裡 Claude Code 輸入框下方的狀態列(#931):逐行原樣保留,另產生一行摘要給收起時顯示。
///
/// 辨識只靠畫面:輸入框是「分隔線、`❯`／`>` 輸入列、分隔線」,下方還有內容才算;只有 Claude 內建的
/// `? for shortcuts` 提示不是自訂狀態列。認不出(不是 Claude Code、被對話框蓋住、狀態列被關掉)回 `nil`。
public struct ClaudeStatusBar: Equatable, Sendable {
    /// 狀態列的每一行(去掉前後空白,App 不重新排版)。
    public let lines: [String]
    /// 收起時顯示的一行:用量與 Context 片段;都沒有時是第一行。
    public let summary: String
    /// 狀態列裡有警告(警告符號或「warning」「limit」字樣)。
    public let hasWarning: Bool

    public static func parse(screen: String) -> ClaudeStatusBar? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: padding) }
        guard let bottomRule = inputBoxBottomRule(in: rows) else { return nil }
        let lines = rows[(bottomRule + 1)...].filter { !$0.isEmpty }
        let content = lines.filter { $0.lowercased() != "? for shortcuts" }
        guard !content.isEmpty else { return nil }
        return ClaudeStatusBar(
            lines: Array(lines), summary: summary(of: Array(lines)), hasWarning: lines.contains(where: isWarning))
    }

    /// 行首尾的空白。SwiftTerm 的空格子在畫面文字裡是 NUL(`\0`),不是空白:分隔線折行後短的那半行、輸入列後面都帶 NUL 尾巴,
    /// 不一起去掉就認不出輸入框(終端機比分隔線窄時狀態列不出現)。
    private static let padding = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{0}"))

    /// 最後一個輸入框(分隔線、輸入列、分隔線)的下分隔線位置。
    private static func inputBoxBottomRule(in rows: [String]) -> Int? {
        guard rows.count >= 3 else { return nil }
        for index in stride(from: rows.count - 1, through: 2, by: -1) {
            guard isRule(rows[index]), isRule(rows[index - 2]), isPrompt(rows[index - 1]) else { continue }
            return index
        }
        return nil
    }

    private static func isRule(_ line: String) -> Bool {
        line.count >= 10 && line.allSatisfy { $0 == "─" || $0 == "━" }
    }

    /// 輸入列:`❯` 開頭(Antigravity 的輸入列是 `>`,不算);`❯ 1. Yes` 這種編號選項是對話框。
    private static func isPrompt(_ line: String) -> Bool {
        guard line.first == "❯" else { return false }
        let rest = line.dropFirst().trimmingCharacters(in: .whitespaces)
        return rest.range(of: #"^\d+\."#, options: .regularExpression) == nil
    }

    private static func isWarning(_ line: String) -> Bool {
        let lowered = line.lowercased()
        return line.contains("⚠") || lowered.contains("warning") || lowered.contains("limit reached")
            || lowered.contains("limit exceeded")
    }

    private static let separators: Set<Character> = ["·", "│", "|", "•"]

    private static func summary(of lines: [String]) -> String {
        let segments = lines.flatMap { line in
            line.split(whereSeparator: { separators.contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let picked = segments.filter { segment in
            segment.range(of: #"\d+\s*%"#, options: .regularExpression) != nil && !isWarning(segment)
        }
        if !picked.isEmpty { return picked.joined(separator: " · ") }
        return lines.first ?? ""
    }
}
