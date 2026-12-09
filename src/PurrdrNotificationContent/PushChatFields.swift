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

    /// `loc-key` → 內文(英文、繁體中文,與字串表一致);`%@` 是 Agent 短名。NSE 取不到 app 的字串表,所以固定一份對照。
    private static let bodies: [String: (en: String, zh: String)] = [
        "%@ needs you.": ("%@ needs you.", "%@ 需要你。"),
        "%@ finished.": ("%@ finished.", "%@ 完成了。"),
        "%@ may be stuck.": ("%@ may be stuck.", "%@ 可能卡住了。"),
        "%@ is still waiting for you.": ("%@ is still waiting for you.", "%@ 仍在等你。"),
        "%@ finished a long task.": ("%@ finished a long task.", "%@ 完成了一項長時間的工作。"),
    ]

    /// 內文:只用 `aps.alert` 的 `loc-key` 與 `loc-args` 組出(Agent 換成短名),**不依賴 `body`**
    /// (server 不送 body、NSE 收到的 body 內容也未驗證)。不是新版面、`loc-key` 不認得就回 `nil`(不動)。
    /// 預覽開啟時由 `PushNotificationEnrichment.previewBody` 在這之後照舊取代內文。
    public static func agentBody(userInfo: [AnyHashable: Any], languages: [String] = Locale.preferredLanguages) -> String? {
        guard let raw = agentArgument(userInfo), let key = alert(userInfo)?["loc-key"] as? String, let template = bodies[key] else { return nil }
        let isChinese = languages.first?.lowercased().hasPrefix("zh") == true
        return (isChinese ? template.zh : template.en).replacingOccurrences(of: "%@", with: agentShortName(raw: raw))
    }

    /// 副標題分隔字串。
    static let separator = " · "

    /// 新版面的副標題整理(只看結構,不比對本機主機名稱——使用者改過名稱也不會誤補):
    /// 後台給「主機 · Workspace」時把第一段(主機)縮成 8 字,其餘原樣(Workspace 含分隔字串也安全)。
    /// 單段(缺 Tab 時只有主機,或後台沒有主機名稱時只有 Workspace,結構上分不出來)一律不動。
    /// 不是新版面、副標題空白(交給舊規則補主機名稱)時回 `nil`。
    static func subtitle(current: String, userInfo: [AnyHashable: Any]) -> String? {
        guard agentArgument(userInfo) != nil else { return nil }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let split = trimmed.range(of: separator) else { return trimmed }
        return hostName(String(trimmed[..<split.lowerBound])) + String(trimmed[split.lowerBound...])
    }
}
