import Foundation
import PurrdrCore

/// 核准卡上的文字:工具輸入預覽與 Claude 選項的標題(核准卡與之後的提問卡共用的純邏輯)。
public enum ApprovalText {
    /// 核准卡的預覽文字:主機排好的 `preview`(found 或 unknown 的備援);沒有(`none`、舊版主機)是空字串。
    /// app 不解讀 `tool_input_json`(spec #1401)。
    public static func preview(of permission: HostServiceProtocol.PermissionContent) -> String {
        guard let preview = permission.preview, preview.state == .found || preview.state == .unknown else { return "" }
        return preview.text ?? ""
    }

    /// 主機的預覽超過上限時會截短並加「…」;其他對話來源的核准沒有別處能看(herdr 可以看終端機),
    /// 這時附上完整的工具輸入。沒截短是 `nil`。
    public static func fullText(of permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?) -> String? {
        let preview = preview(of: permission)
        guard source == .agentSource, preview.count > previewLimit, preview.hasSuffix("…"), !permission.toolInputJson.isEmpty else { return nil }
        return permission.toolInputJson
    }

    /// 主機預覽保留的字數(purrdr.host `approval_preview.rs`)。
    private static let previewLimit = 2000

    /// 指令類請求的工作資料夾(主機從 Codex 的 shell 指令取出);沒有是 `nil`。
    public static func workingFolder(of permission: HostServiceProtocol.PermissionContent) -> String? {
        guard let folder = permission.preview?.workingDirectory, !folder.isEmpty else { return nil }
        return folder
    }

    /// 選項的標題:畫面來源的選項主機附了 `label` 就用它(app 不分析它的內容);Claude 的建議例如「永遠允許 Bash(cargo test:*)」;看不懂就用編號。
    public static func optionTitle(_ option: HostServiceProtocol.PermissionOption) -> String {
        if let label = option.label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { return label }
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
}
