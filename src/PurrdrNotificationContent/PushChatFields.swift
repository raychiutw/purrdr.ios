import Foundation

/// 推播欄位統一(#1229、ADR-0032):標題 Tab 名稱、副標題「主機 · Workspace」、內文帶 Agent 短名。
///
/// Notification Service Extension 只能連結本 target(不能帶 PurrdrCore,記憶體上限約 24 MB),所以聊天列的縮寫規則
/// (`ChatRowLabels`:主機 ≤8 字、Claude Code 縮成 Claude)在這裡有一份;兩邊由 `PushChatFieldsTests` 比對一致。
public enum PushChatFields {
    /// 後台(purrdr.server#91)帶 Agent 種類時改用的 `loc-key`:`%@` 是原始 Agent 種類(例如 `claude`)。
    /// 預約送出暫停的 `loc-args` 是 Tab 名稱,不在這裡。
    public static let agentLocKeys: Set<String> = [
        "%@ needs you.", "%@ finished.", "%@ may be stuck.", "%@ is still waiting for you.", "%@ finished a long task.",
    ]

    /// 主機名稱的字數上限(含刪節號),同 `ChatRowLabels.hostNameLimit`。
    public static let hostNameLimit = 8

    /// 主機名稱最多 8 個字;超過截成 7 個字加「…」。
    public static func hostName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > hostNameLimit else { return trimmed }
        let head = String(trimmed.prefix(hostNameLimit - 1)).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }

    /// herdr 的 Agent 正式名稱 → 短名(同 `ChatRowLabels.agentName`:顯示名稱,Claude Code 縮成 Claude)。
    private static let agentShortNames: [String: String] = [
        "claude": "Claude", "codex": "Codex", "gemini": "Gemini", "opencode": "opencode", "copilot": "GitHub Copilot",
        "grok": "Grok", "agy": "Antigravity", "pi": "Pi", "omp": "OMP", "cline": "Cline", "amp": "Amp", "droid": "Droid",
        "cursor": "Cursor", "devin": "Devin", "mastracode": "Mastra Code", "kimi": "Kimi", "kiro": "Kiro", "hermes": "Hermes",
        "kilo": "Kilo", "qodercli": "Qoder", "qwen": "Qwen", "letta": "Letta", "maki": "Maki", "muse": "Muse",
    ]

    /// 原始 Agent 種類 → 短名;不認得就原文。
    public static func agentShortName(raw: String) -> String {
        agentShortNames[raw] ?? raw
    }

    private static func alert(_ userInfo: [AnyHashable: Any]) -> [AnyHashable: Any]? {
        (userInfo["aps"] as? [AnyHashable: Any])?["alert"] as? [AnyHashable: Any]
    }

    /// 這則推播是不是新欄位版面(`loc-key` 是 `%@ …` 且 `loc-args` 第一個是 Agent 種類)。
    static func agentArgument(_ userInfo: [AnyHashable: Any]) -> String? {
        guard let alert = alert(userInfo), let key = alert["loc-key"] as? String, agentLocKeys.contains(key),
              let args = alert["loc-args"] as? [Any], let raw = args.first as? String, !raw.isEmpty
        else { return nil }
        return raw
    }

    /// 內文:系統以原始 Agent 種類代入 `%@`(「claude needs you.」),把它換成短名。
    /// 不是新版面、Agent 沒有短名(縮寫與原文相同)、內文空白或沒有出現原文時回 `nil`(不動)。
    public static func agentBody(current: String, userInfo: [AnyHashable: Any]) -> String? {
        guard let raw = agentArgument(userInfo), !current.isEmpty else { return nil }
        let short = agentShortName(raw: raw)
        guard short != raw, let range = current.range(of: raw) else { return nil }
        return current.replacingCharacters(in: range, with: short)
    }

    /// 副標題分隔字串。
    static let separator = " · "

    /// 新版面的副標題整理:後台給「主機 · Workspace」時把主機縮成 8 字;後台不知道主機名稱(只有 Workspace)就用本機對應表補成「主機 · Workspace」。
    /// 不是新版面、副標題空白(交給舊規則補主機名稱)時回 `nil`。
    static func subtitle(current: String, userInfo: [AnyHashable: Any], hostName fullName: String?) -> String? {
        guard agentArgument(userInfo) != nil else { return nil }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let split = trimmed.range(of: separator) {
            let host = String(trimmed[..<split.lowerBound])
            return hostName(host) + String(trimmed[split.lowerBound...])
        }
        guard let fullName, !fullName.isEmpty else { return trimmed }
        // 只有主機名稱(沒有 Tab 時標題已是 Workspace):縮寫,不重複補。
        if trimmed == fullName || trimmed == hostName(fullName) { return hostName(fullName) }
        return hostName(fullName) + separator + trimmed
    }
}
