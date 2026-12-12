import Foundation

/// 即時動態與桌面小工具的內容(#763、ADR-0004 更新、purrdr.server#54)。
///
/// 放在「無依賴」的 target:Widget extension 記憶體很小,只連結這裡,不能帶整個 PurrdrCore。
/// 欄位名稱與型別必須和後台推來的 `content-state` 一致(`updatedAt` 是 Unix 秒的整數)。
/// **刻意沒有對話內容或對話標題欄位**(spec 故事 64):型別上就放不進去。
/// `workspace`、`tab` 是使用者自己取的名稱(ADR-0032,#1227),後台有帶才有。

/// 一列的狀態。後台只送 `running`、`waiting`(需要你)、`done`;不認得的值(較新版本才有)當 `unknown`,不讓整份失敗。
public enum LiveActivityRowState: String, Codable, Sendable, Equatable {
    case running
    case waiting
    case done
    case unknown

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LiveActivityRowState(rawValue: raw) ?? .unknown
    }
}

/// 即時動態與小工具的一列:一個 Agent。
public struct LiveActivityRow: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Agent 的 id(pane id)。
    public var id: String
    /// Agent 種類代號,如 `claude`、`codex`、`agy`。
    public var agent: String
    public var state: LiveActivityRowState
    /// 電腦名稱;不知道是 `nil`。
    public var host: String?
    /// 主機的推播配對雜湊:點開時用來找主機。
    public var pairing: String
    /// 「需要你」的核准卡識別;沒有是 `nil`。
    public var approvalId: String?
    /// 最後一次回報的時間(Unix 秒)。
    public var updatedAt: Int
    /// Workspace 名稱(使用者取的);後台沒帶(舊後台或主機還沒送)是 `nil`。
    public var workspace: String?
    /// Tab 名稱(使用者取的);沒帶是 `nil`。
    public var tab: String?

    public init(
        id: String, agent: String, state: LiveActivityRowState, host: String?, pairing: String, approvalId: String?, updatedAt: Int,
        workspace: String? = nil, tab: String? = nil
    ) {
        self.id = id
        self.agent = agent
        self.state = state
        self.host = host
        self.pairing = pairing
        self.approvalId = approvalId
        self.updatedAt = updatedAt
        self.workspace = workspace
        self.tab = tab
    }

    // 沒有值也要編出 `null`(後台約定每個欄位都在)。
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(agent, forKey: .agent)
        try container.encode(state, forKey: .state)
        try container.encode(host, forKey: .host)
        try container.encode(pairing, forKey: .pairing)
        try container.encode(approvalId, forKey: .approvalId)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(workspace, forKey: .workspace)
        try container.encodeIfPresent(tab, forKey: .tab)
    }
}

/// 一張即時動態(也是小工具)的完整內容。
public struct LiveActivityContentState: Codable, Sendable, Equatable, Hashable {
    /// 最多 3 列,排序好的。
    public var rows: [LiveActivityRow]
    /// 超過上限而沒顯示的數量。
    public var hidden: Int
    /// 全部「需要你」的數量(含沒顯示的)。
    public var needsYou: Int

    public static let empty = LiveActivityContentState(rows: [], hidden: 0, needsYou: 0)

    public init(rows: [LiveActivityRow], hidden: Int, needsYou: Int) {
        self.rows = rows
        self.hidden = hidden
        self.needsYou = needsYou
    }

    public var isEmpty: Bool { rows.isEmpty }
}

/// 合成與過期規則(與後台 `src/live-activity.ts` 相同,#54)。
public enum LiveActivityRules {
    public static let maximumRows = 3
    /// 各狀態從最後一次回報算起的壽命(秒):執行中 2 小時、等待中 24 小時、完成 15 分。
    public static func lifetime(of state: LiveActivityRowState) -> Int {
        switch state {
        case .running, .unknown: 2 * 3600
        case .waiting: 24 * 3600
        case .done: 15 * 60
        }
    }

    /// 到點即過期。
    public static func isExpired(_ row: LiveActivityRow, now: Int) -> Bool {
        now >= row.updatedAt + lifetime(of: row.state)
    }

    /// 這列到期的時間(Unix 秒)。
    public static func expiry(of row: LiveActivityRow) -> Int {
        row.updatedAt + lifetime(of: row.state)
    }

    private static func rank(_ state: LiveActivityRowState) -> Int {
        switch state {
        case .waiting: 0
        case .running, .unknown: 1
        case .done: 2
        }
    }

    /// 過期的列先拿掉(不佔名額);需要你優先,其次執行中、完成;同狀態新的在前,再依 id;只留前 3 列(ADR-0032;順序與聊天排序的 `ChatStatusOrder` 一致,`LiveActivityRowTextTests` 比對)。
    public static func compose(_ rows: [LiveActivityRow], now: Int) -> LiveActivityContentState {
        let live = rows.filter { !isExpired($0, now: now) }
        let sorted = live.sorted { lhs, rhs in
            if rank(lhs.state) != rank(rhs.state) { return rank(lhs.state) < rank(rhs.state) }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }
        return LiveActivityContentState(
            rows: Array(sorted.prefix(maximumRows)), hidden: max(0, sorted.count - maximumRows),
            needsYou: live.filter { $0.state == .waiting }.count)
    }

    /// 顯示用:已過期的列拿掉(小工具與登出後讀到舊資料時),沒有內容回空。
    public static func visible(_ content: LiveActivityContentState?, now: Int) -> LiveActivityContentState {
        guard let content else { return .empty }
        let live = content.rows.filter { !isExpired($0, now: now) }
        guard live.count != content.rows.count else { return content }
        let expiredWaiting = content.rows.filter { $0.state == .waiting && isExpired($0, now: now) }.count
        return LiveActivityContentState(rows: live, hidden: content.hidden, needsYou: max(0, content.needsYou - expiredWaiting))
    }

    /// 顯示中的列最早到期的時間(Unix 秒);沒有列是 `nil`。
    public static func nextExpiry(of content: LiveActivityContentState) -> Int? {
        content.rows.map(expiry(of:)).min()
    }

    /// 沒有推播配對的主機:即時動態與小工具的 `pairing` 欄位改放主機識別,點開時由 app 以它找到主機(後台推來的列一律是配對雜湊)。
    public static let localPairingPrefix = "local:"

    public static func localPairing(hostID: String) -> String { localPairingPrefix + hostID }

    /// Agent 種類代號的顯示名稱;不認得的原樣。
    /// 小工具 extension 不能帶核心(記憶體上限),所以這裡是顯示用的對照表,不是以 Agent 名稱分流的邏輯。
    private static let agentNames: [String: String] = ["claude": "Claude Code", "codex": "Codex", "agy": "Antigravity"]

    public static func agentName(_ code: String) -> String { agentNames[code] ?? code }

    /// 這幾列是不是來自多台主機(依推播配對分):只有一台就不必在每列寫主機名稱。
    public static func showsHost(in rows: [LiveActivityRow]) -> Bool {
        Set(rows.map(\.pairing)).count > 1
    }

    /// 一列要顯示的兩行字。
    public struct RowText: Equatable, Sendable {
        public var title: String
        public var detail: String
    }

    /// 每列欄位(ADR-0032):標題 Tab 名稱,副標題「主機 · Workspace · Agent 短名」(只有一台主機時省略主機)。
    /// 後台沒帶 Tab 與 Workspace(舊後台、主機還沒送)時退回舊顯示:Agent 全名與主機;只缺 Tab 時標題用 Agent 全名。
    public static func text(for row: LiveActivityRow, showsHost: Bool) -> RowText {
        func clean(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let tab = clean(row.tab), workspace = clean(row.workspace)
        guard tab != nil || workspace != nil else {
            return RowText(title: agentName(row.agent), detail: row.host.flatMap(clean) ?? "")
        }
        var parts: [String] = []
        if showsHost, let host = clean(row.host) { parts.append(PushChatFields.hostName(host)) }
        if let workspace { parts.append(workspace) }
        parts.append(PushChatFields.agentShortName(raw: row.agent))
        return RowText(title: tab ?? agentName(row.agent), detail: parts.joined(separator: " · "))
    }
}

/// 點即時動態或小工具的一列時開啟的連結:`purrdr://activity?pairing=…&id=…[&approval=…]`。
/// 「需要你」帶核准卡識別,app 開到該 Agent 的聊天(核准卡在底部)。
public struct LiveActivityLink: Equatable, Sendable {
    public var pairing: String
    public var agentID: String
    public var approvalId: String?

    public init(pairing: String, agentID: String, approvalId: String? = nil) {
        self.pairing = pairing
        self.agentID = agentID
        self.approvalId = approvalId
    }

    public init(row: LiveActivityRow) {
        self.init(pairing: row.pairing, agentID: row.id, approvalId: row.state == .waiting ? row.approvalId : nil)
    }

    public init?(url: URL) {
        guard let scheme = url.scheme?.lowercased(), AppIdentity.current.acceptedLinkSchemes.contains(scheme), url.host()?.lowercased() == "activity",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let pairing = items.first(where: { $0.name == "pairing" })?.value, !pairing.isEmpty,
              let id = items.first(where: { $0.name == "id" })?.value, !id.isEmpty
        else { return nil }
        let approval = items.first(where: { $0.name == "approval" })?.value.flatMap { $0.isEmpty ? nil : $0 }
        self.init(pairing: pairing, agentID: id, approvalId: approval)
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = AppIdentity.current.urlScheme
        components.host = "activity"
        components.queryItems = [URLQueryItem(name: "pairing", value: pairing), URLQueryItem(name: "id", value: agentID)]
            + (approvalId.map { [URLQueryItem(name: "approval", value: $0)] } ?? [])
        return components.url ?? Self.overviewURL
    }

    /// 沒有指定 Agent(空的小工具、標頭):只開 app 的聊天列表。
    public static var overviewURL: URL { URL(string: "\(AppIdentity.current.urlScheme)://chats") ?? URL(fileURLWithPath: "/") }
}

/// app 寫、小工具讀的最新內容(正式是 App Group)。
public protocol LiveActivitySnapshotSharing: Sendable {
    func save(_ content: LiveActivityContentState)
    func load() -> LiveActivityContentState?
    func clear()
}

/// 存在 `UserDefaults` 套件(正式是 App Group `group.com.raychiu.purrdr`)。內容只有 `LiveActivityContentState` 的欄位。
/// `@unchecked`:唯一的儲存屬性是 `let defaults`,`UserDefaults` 官方文件保證執行緒安全。
public struct UserDefaultsLiveActivitySnapshot: LiveActivitySnapshotSharing, @unchecked Sendable {
    public static var appGroupID: String { AppIdentity.current.appGroup }
    static let key = "liveActivity.snapshot"
    private let defaults: UserDefaults?

    public init(suiteName: String = UserDefaultsLiveActivitySnapshot.appGroupID) {
        defaults = UserDefaults(suiteName: suiteName)
    }

    public func save(_ content: LiveActivityContentState) {
        guard let data = try? JSONEncoder().encode(content) else { return }
        defaults?.set(data, forKey: Self.key)
    }

    public func load() -> LiveActivityContentState? {
        guard let data = defaults?.data(forKey: Self.key) else { return nil }
        return try? JSONDecoder().decode(LiveActivityContentState.self, from: data)
    }

    public func clear() {
        defaults?.removeObject(forKey: Self.key)
    }
}

/// 測試與 UI 測試用:不寫共用位置。
public final class InMemoryLiveActivitySnapshot: LiveActivitySnapshotSharing, @unchecked Sendable {
    private let lock = NSLock()
    private var content: LiveActivityContentState?

    public init() {}

    public func save(_ content: LiveActivityContentState) {
        lock.withLock { self.content = content }
    }

    public func load() -> LiveActivityContentState? { lock.withLock { content } }

    public func clear() {
        lock.withLock { content = nil }
    }
}
