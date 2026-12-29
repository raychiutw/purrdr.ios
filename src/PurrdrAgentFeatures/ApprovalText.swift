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

    /// 其他對話來源的核准沒有終端機可看:工具輸入比預覽多時(寫檔只預覽路徑、預覽被截短)可以展開完整內容。
    /// 主機只送看得完整的請求,所以這就是來源給的全部。沒有更多東西是 `nil`。
    public static func fullText(of permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?) -> String? {
        guard source == .agentSource, !permission.toolInputJson.isEmpty, permission.toolInputJson != preview(of: permission) else { return nil }
        return permission.toolInputJson
    }

    /// 要不要提醒「看不到要改什麼就先到別處看」:只看得到檔案路徑(任何來源),或其他對話來源給的不是指令
    /// (可能只有一句話,app 不解讀工具輸入,分不出有沒有附上要改的內容)。只提醒,不擋允許。
    public static func mayHideChanges(_ permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?) -> Bool {
        permission.preview?.kind == .path || (source == .agentSource && permission.preview?.kind != .command)
    }

    /// 畫面來源的核准內容裡的一段。
    public struct ScreenDetail: Equatable, Sendable {
        public enum Kind: String, Sendable { case summary, content, note, question }
        public var kind: Kind
        public var text: String

        public init(kind: Kind, text: String) {
            self.kind = kind
            self.text = text
        }
    }

    /// 主機從畫面讀出的核准內容(`screen_details`),照摘要、內容、備註、問題的順序;沒有或空的不列。
    public static func screenDetails(of permission: HostServiceProtocol.PermissionContent) -> [ScreenDetail] {
        guard let details = permission.screenDetails else { return [] }
        let parts: [(ScreenDetail.Kind, String?)] = [
            (.summary, details.summary), (.content, details.content), (.note, details.note), (.question, details.question),
        ]
        return parts.compactMap { kind, text in
            guard let text, !text.isEmpty else { return nil }
            return ScreenDetail(kind: kind, text: text)
        }
    }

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
