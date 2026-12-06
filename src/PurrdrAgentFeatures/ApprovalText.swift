import Foundation
import PurrdrCore

/// 核准卡上的文字:工具輸入預覽與 Claude 選項的標題(核准卡與之後的提問卡共用的純邏輯)。
public enum ApprovalText {
    /// 預覽最多顯示幾個字。
    private static let previewLimit = 2_000

    /// 要批准的內容:常見欄位(指令、Antigravity 的 CommandLine、路徑、網址)的值;沒有就是原文。
    public static func inputPreview(_ toolInputJSON: String) -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(toolInputJSON.utf8))) as? [String: Any] else {
            return truncated(toolInputJSON)
        }
        for key in ["command", "CommandLine", "file_path", "path", "url"] {
            if let value = object[key] as? String, !value.isEmpty { return truncated(value) }
        }
        return truncated(toolInputJSON)
    }

    /// Claude 選項的標題,例如「永遠允許 Bash(cargo test:*)」;看不懂就用編號。
    public static func optionTitle(_ option: HostServiceProtocol.PermissionOption) -> String {
        if let suggestion = (try? JSONSerialization.jsonObject(with: Data(option.suggestionJson.utf8))) as? [String: Any] {
            switch suggestion["type"] as? String {
            case "addRules":
                let rules = (suggestion["rules"] as? [[String: Any]] ?? []).compactMap(ruleText)
                if !rules.isEmpty, (suggestion["behavior"] as? String ?? "allow") == "allow" {
                    let joined = rules.joined(separator: ", ")
                    return String(localized: "Always allow \(joined)")
                }
            case "setMode":
                if let mode = suggestion["mode"] as? String, !mode.isEmpty { return String(localized: "Switch to \(mode) mode") }
            default:
                break
            }
        }
        return String(localized: "Option \(option.index + 1)")
    }

    private static func ruleText(_ rule: [String: Any]) -> String? {
        guard let toolName = rule["toolName"] as? String, !toolName.isEmpty else { return nil }
        guard let content = rule["ruleContent"] as? String, !content.isEmpty else { return toolName }
        return "\(toolName)(\(content))"
    }

    private static func truncated(_ text: String) -> String {
        text.count > previewLimit ? String(text.prefix(previewLimit)) + "…" : text
    }
}
