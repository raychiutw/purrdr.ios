import Foundation

/// Agent 種類的名稱表:**別名 → 正式名稱**與**正式名稱 → 頭像色票**的唯一來源。
///
/// 放在無依賴的 target,小工具 extension 才查得到;核心的 `AgentID` 解析別名時也引用這張表(不另寫一份)。
/// 全 app 只有這個檔案與 `AgentProfile.swift` 可以把 Agent 名稱字串當字典鍵(`AgentStringGuardTests` 守門)。
/// 正式名稱與 `AgentID.allCases` 的對應由測試逐一比對。
public enum AgentNames {
    /// 正式名稱 → 別名(照 herdr `lookup_agent`;含舊版 Purrdr 的誤用拼法)。沒有別名的種類不用列。
    public static let aliases: [String: [String]] = [
        "claude": ["claude-code"],
        "cursor": ["cursor-agent"],
        "devin": ["devin-cli", "devin cli"],
        "agy": ["antigravity", "antigravity-cli"],
        "cline": [".cline"],
        "mastracode": ["mastra-code", "mastra code"],
        "opencode": ["opencode2", "open-code", "open_code"],
        "copilot": ["github-copilot", "ghcs", "github_copilot"],
        "kimi": ["kimi-code", "kimi code"],
        "kiro": ["kiro-cli"],
        "amp": ["amp-local"],
        "hermes": ["hermes-agent"],
        "kilo": ["kilo-code", "kilo code"],
        "qodercli": ["qoderclicn", "qoder", "qodercn"],
        "qwen": ["qwen-code", "qwen code"],
        "letta": ["letta-code", "letta code"],
        "muse": ["muse-code", "muse-cli"],
    ]

    private static let canonicalByAlias: [String: String] = {
        var table: [String: String] = [:]
        for (canonical, names) in aliases { for name in names { table[name] = canonical } }
        return table
    }()

    /// 別名換成正式名稱;已經是正式名稱或不認得的原樣回傳。
    public static func canonical(_ name: String) -> String { canonicalByAlias[name] ?? name }

    /// 原始 Agent 代號(含別名)→ 全名;不認得是 `nil`。
    public static func fullName(raw: String) -> String? {
        let name = canonical(raw)
        return displayNames[name] ?? shortNames[name]
    }

    /// 即時動態顯示用的名稱(以正式名稱為鍵)。
    static let displayNames: [String: String] = ["claude": "Claude Code", "codex": "Codex", "agy": "Antigravity"]

    /// 正式名稱 → 短名(同 `ChatRowLabels.agentName`:顯示名稱,Claude Code 縮成 Claude)。
    static let shortNames: [String: String] = [
        "claude": "Claude", "codex": "Codex", "gemini": "Gemini", "opencode": "opencode", "copilot": "GitHub Copilot",
        "agy": "Antigravity", "cline": "Cline", "amp": "Amp", "droid": "Droid",
        "cursor": "Cursor", "devin": "Devin", "mastracode": "Mastra Code", "kimi": "Kimi", "kiro": "Kiro", "hermes": "Hermes",
        "kilo": "Kilo", "qodercli": "Qoder", "qwen": "Qwen", "letta": "Letta", "maki": "Maki", "muse": "Muse",
    ]

    /// 有專屬頭像色票的種類(以正式名稱為鍵)。
    static let avatarStyles: [String: AgentAvatarStyle] = [
        "claude": .claude, "codex": .codex, "gemini": .gemini, "opencode": .opencode, "copilot": .copilot, "agy": .antigravity,
    ]
}
