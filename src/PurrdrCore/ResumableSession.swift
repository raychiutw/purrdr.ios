import Foundation

/// 資料夾過去的一個 Agent session,給新增聊天「續接」用(#309;主機服務 `sessions.list`)。
public struct ResumableSession: Sendable, Equatable, Identifiable {
    /// session id,可直接當續接的參數。
    public var id: String
    /// 對話紀錄最後修改時間;主機給的格式看不懂時是 `nil`。
    public var modified: Date?
    /// 第一則使用者訊息的摘要;主機找不到時是 `nil`。
    public var summary: String?

    /// 這個 session 是哪種 Agent 的(herdr 的 kind:`claude`、`codex`);只有整台主機的清單帶。
    public var agentKind: String?
    /// 這個 session 的工作資料夾;只有整台主機的清單帶。
    public var cwd: String?

    public init(id: String, modified: Date? = nil, summary: String? = nil, agentKind: String? = nil, cwd: String? = nil) {
        self.id = id
        self.modified = modified
        self.summary = summary
        self.agentKind = agentKind
        self.cwd = cwd
    }
}

/// 整台主機最近、目前沒開著的 session(`sessions.list` 不帶 cwd,purrdr.host#412)。
public struct HostSessionListing: Sendable, Equatable {
    /// 新到舊。
    public var sessions: [ResumableSession]
    /// herdr 暫時讀不到目前開著的 session:清單裡可能含有正在跑的。
    public var runningUnknown: Bool

    public init(sessions: [ResumableSession], runningUnknown: Bool = false) {
        self.sessions = sessions
        self.runningUnknown = runningUnknown
    }
}
