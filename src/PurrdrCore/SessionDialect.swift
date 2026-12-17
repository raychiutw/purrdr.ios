import Foundation

/// Agent 設定檔的 session 組(ADR-0013、#442):新聊天(種類與啟動參數)、恢復舊 session。session 標題由主機判斷(`title_is_default`／`session_title`,#1401)。
///
/// 方言是常數表,以 `name` 為身分。session 狀態(status line、context、model／effort)在對話紀錄組
/// (`TranscriptDialect.readsSessionStatus`)與畫面組。
public struct SessionDialect: Sendable, Equatable {
    public typealias Verification = TranscriptDialect.Verification

    public let name: String
    public let verification: Verification
    /// app 能開新聊天(`herdr agent start --kind <正式名稱>`)。
    public let startsNewChat: Bool
    /// 啟動時帶權限模式的旗標(Claude Code 的 `--permission-mode`);`nil` 表示沒有這個選項。
    public let permissionModeFlag: String?
    /// 主機服務列出與恢復過去 session 的種類;`nil` 表示不能恢復。
    public let resumeKind: String?
    /// 恢復指定對話的啟動旗標,後面接對話 id(Antigravity 的 `--conversation <id>`);`nil` 表示沒有。
    public let resumeConversationFlag: String?
    /// 接續最近一次對話的啟動旗標(Antigravity 的 `-c`);`nil` 表示沒有。
    public let continueFlag: String?
    /// 由 Purrdr 啟動這種 Agent 時一律帶的啟動參數(Codex 的 `--no-daemon`,#400);空表示沒有。
    /// 也是 session 回報不了時給使用者的解法(在電腦上以同樣參數開新對話)。
    public let launchArguments: [String]
    /// 在電腦上啟動這種 Agent 的指令名稱(只有需要給使用者可拷貝的啟動指令時才有,Codex 的 `codex`)。
    public let executableName: String?

    /// session 回報不了時給使用者的解法:以 `launchArguments` 啟動的完整指令(`codex --no-daemon`);沒有啟動參數或指令名稱就是 `nil`。
    public var launchCommand: String? {
        guard let executableName, !launchArguments.isEmpty else { return nil }
        return ([executableName] + launchArguments).joined(separator: " ")
    }

    /// herdr 的 Codex 整合與 Codex 共用 daemon 不相容(herdr#4649),`--no-daemon` 是 herdr 官方解法。
    public static let noDaemonFlag = "--no-daemon"

    init(
        name: String, verification: Verification, startsNewChat: Bool = false, permissionModeFlag: String? = nil,
        resumeKind: String? = nil,
        resumeConversationFlag: String? = nil, continueFlag: String? = nil, launchArguments: [String] = [], executableName: String? = nil
    ) {
        self.launchArguments = launchArguments
        self.executableName = executableName
        self.resumeConversationFlag = resumeConversationFlag
        self.continueFlag = continueFlag
        self.name = name
        self.verification = verification
        self.startsNewChat = startsNewChat
        self.permissionModeFlag = permissionModeFlag
        self.resumeKind = resumeKind
    }
}

extension SessionDialect {
    static let claude = SessionDialect(
        name: "claude", verification: .verified(agentVersion: "Claude Code 2.1.300–2.1.325"), startsNewChat: true,
        permissionModeFlag: "--permission-mode", resumeKind: "claude"
    )
    static let codex = SessionDialect(
        name: "codex", verification: .verified(agentVersion: "Codex 0.157–0.163"), startsNewChat: true, resumeKind: "codex",
        launchArguments: [noDaemonFlag], executableName: "codex"
    )
    /// Antigravity:能開新聊天(`--kind agy`);恢復用啟動旗標 `--conversation <id>`、接續最近一次用 `-c`(agy 1.5.14 `--help`)。
    /// 主機服務還不能列出 agy 的過去 session(`resumeKind` 為 `nil`;`agy conversations list` 能否列出舊對話尚未在有裝 agy 的主機確認),所以畫面退回「接續最近一次」。
    static let antigravity = SessionDialect(
        name: "antigravity", verification: .verified(agentVersion: "Antigravity CLI 1.5.14"), startsNewChat: true,
        resumeConversationFlag: "--conversation", continueFlag: "-c"
    )
    /// 其他種類:不能開新聊天、不能恢復;標題照 herdr 回報。
    public static let generic = SessionDialect(name: "generic", verification: .unverified(documentedFor: "none"))
}

extension AgentID {
    /// 主機服務能恢復過去 session 的種類。
    public var supportsResume: Bool { AgentCatalog.profile(for: self).session.resumeKind != nil }
}
