import Foundation

/// Agent 設定檔的 session 組(ADR-0013、#442):新聊天(種類與啟動參數)、恢復舊 session、session 標題規則。
///
/// 方言是常數表,以 `name` 為身分。session 狀態(status line、context、model／effort)在對話紀錄組
/// (`TranscriptDialect.readsSessionStatus`)與畫面組。
public struct SessionDialect: Sendable, Equatable {
    public typealias Verification = TranscriptDialect.Verification

    /// session 標題從 herdr 回報的欄位取哪一個、怎麼整理。
    public enum TitleRule: Sendable, Equatable {
        /// herdr 的 `title`,沒有才用終端機標題。
        case sessionTitleThenTerminal
        /// Codex:`title` 是被截斷的第一個 prompt;真正的名稱是終端機標題去掉結尾「 | 資料夾」。
        case terminalTitleBeforeFolderSuffix
        /// Grok:終端機標題取「 - grok」前一段,去掉前導 spinner 與「Action Required」。
        case grokTerminalTitle
    }

    public let name: String
    public let verification: Verification
    /// app 能開新聊天(`herdr agent start --kind <正式名稱>`)。
    public let startsNewChat: Bool
    /// 啟動時帶權限模式的旗標(Claude Code 的 `--permission-mode`);`nil` 表示沒有這個選項。
    public let permissionModeFlag: String?
    /// 主機服務列出與恢復過去 session 的種類;`nil` 表示不能恢復。
    public let resumeKind: String?
    public let titleRule: TitleRule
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
        resumeKind: String? = nil, titleRule: TitleRule = .sessionTitleThenTerminal,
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
        self.titleRule = titleRule
    }

    /// Session 標題:哪個欄位才是標題依規則而定;預設終端機標題、resume 指令、像 session id 的字串都不算。
    public func title(sessionTitle: String?, terminalTitle: String?) -> String? {
        let candidate: String? = switch titleRule {
        case .sessionTitleThenTerminal: sessionTitle ?? terminalTitle
        case .terminalTitleBeforeFolderSuffix:
            terminalTitle.flatMap { title in
                title.range(of: " | ", options: .backwards).map { String(title[..<$0.lowerBound]) }
            }
        case .grokTerminalTitle: terminalTitle.map(Self.grokTitle)
        }
        guard let title = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              !Self.isDefaultTerminalTitle(title) else { return nil }
        return title
    }

    private static func grokTitle(_ terminalTitle: String) -> String {
        var title = terminalTitle
        if let suffix = title.range(of: " - grok", options: [.backwards, .caseInsensitive]) {
            title = String(title[..<suffix.lowerBound])
        }
        title = title.replacingOccurrences(of: "Action Required", with: "")
        return String(title.drop { !$0.isLetter && !$0.isNumber })
    }

    private static let defaultTitles: Set<String> = ["claude code", "claude", "codex", "grok", "omp", "agy"]

    private static func isDefaultTerminalTitle(_ title: String) -> Bool {
        let lowered = title.lowercased()
        if defaultTitles.contains(lowered) { return true }
        if lowered.contains("--resume") || lowered.contains("--continue") || lowered.hasPrefix("codex resume") { return true }
        // 含 UUID 片段(8-4 位十六進位)的多半是 session id。
        return containsUUIDPrefix(lowered)
    }

    /// 等同 `/[0-9a-f]{8}-[0-9a-f]{4}/`,但不用 regex:Regex 每次呼叫都在執行期解析,
    /// 列表每次重算每列都跑一次(#923,0.56.0 的 CPU 報告)。以 Character 比對,語意與 regex 的預設(字素)一致。
    static func containsUUIDPrefix(_ text: String) -> Bool {
        func isHex(_ c: Character) -> Bool {
            guard let v = c.asciiValue else { return false }
            return (48...57).contains(v) || (97...102).contains(v)
        }
        var hexRun = 0  // 目前連續的十六進位字元數
        var afterDash = -1  // 8 個十六進位後的「-」之後已連續的十六進位數;-1 = 不在這個狀態
        for c in text {
            if afterDash >= 0 {
                if isHex(c) {
                    afterDash += 1
                    if afterDash == 4 { return true }
                    continue
                }
                afterDash = -1
            }
            if isHex(c) {
                hexRun += 1
            } else {
                if c == "-", hexRun >= 8 { afterDash = 0 }
                hexRun = 0
            }
        }
        return false
    }
}

extension SessionDialect {
    static let claude = SessionDialect(
        name: "claude", verification: .verified(agentVersion: "Claude Code 2.1.300–2.1.325"), startsNewChat: true,
        permissionModeFlag: "--permission-mode", resumeKind: "claude"
    )
    static let codex = SessionDialect(
        name: "codex", verification: .verified(agentVersion: "Codex 0.157–0.163"), startsNewChat: true, resumeKind: "codex",
        titleRule: .terminalTitleBeforeFolderSuffix, launchArguments: [noDaemonFlag], executableName: "codex"
    )
    static let grok = SessionDialect(
        name: "grok", verification: .unverified(documentedFor: "Grok 1.0.52"), startsNewChat: true, titleRule: .grokTerminalTitle
    )
    /// Antigravity:能開新聊天(`--kind agy`);恢復用啟動旗標 `--conversation <id>`、接續最近一次用 `-c`(agy 1.5.14 `--help`)。
    /// 主機服務還不能列出 agy 的過去 session(`resumeKind` 為 `nil`;`agy conversations list` 能否列出舊對話尚未在有裝 agy 的主機確認),所以畫面退回「接續最近一次」。
    static let antigravity = SessionDialect(
        name: "antigravity", verification: .verified(agentVersion: "Antigravity CLI 1.5.14"), startsNewChat: true,
        resumeConversationFlag: "--conversation", continueFlag: "-c"
    )
    static let piJournal = SessionDialect(
        name: "pi-journal", verification: .unverified(documentedFor: "Pi coding-agent"), startsNewChat: true
    )
    /// 其他種類:不能開新聊天、不能恢復;標題照 herdr 回報。
    public static let generic = SessionDialect(name: "generic", verification: .unverified(documentedFor: "none"))
}

extension AgentID {
    /// 主機服務能恢復過去 session 的種類。
    public var supportsResume: Bool { AgentCatalog.profile(for: self).session.resumeKind != nil }
}
