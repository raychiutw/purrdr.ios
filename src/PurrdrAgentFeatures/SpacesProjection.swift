import Foundation
import PurrdrCore

/// Spaces 檢視的一段(#275,原型 purrdr-screens 定案版):一台主機上的一個 workspace,段內每個 Tab 一列。
public struct SpacesSection: Identifiable, Equatable, Sendable {
    public var host: HostSelection
    public var hostName: String
    public var hostIcon: HostIcon
    /// `nil` 是沒有 Workspace 的對話(依來源名稱一段)。
    public var workspaceID: String?
    /// Workspace 名稱(沒有時是 workspace id);沒有 Workspace 時是來源名稱。
    public var workspace: String
    public var tabs: [SpacesTab]

    /// 主機身分 + workspace id(`w1` 在每台主機都有)。
    public var id: String { "\(host.storedValue)/\(workspaceID ?? "source/\(workspace)")" }

    public init(
        host: HostSelection, hostName: String, hostIcon: HostIcon, workspaceID: String?, workspace: String, tabs: [SpacesTab]
    ) {
        self.host = host
        self.hostName = hostName
        self.hostIcon = hostIcon
        self.workspaceID = workspaceID
        self.workspace = workspace
        self.tabs = tabs
    }
}

/// Spaces 檢視的一列：一個 Tab(herdr 沒有回報 Tab 的 pane 自成一列)。
public struct SpacesTab: Identifiable, Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// 只有一個 pane:直接開(Agent 開對話、其他開 Pane 終端機，同一個 `ChatRoute` 由畫面分辨)。
        case pane(ChatRoute)
        /// 多個 pane:開那個 Tab 的版面圖選 Pane。
        case layout(workspaceID: String, tabID: String)
    }

    /// 列首頭像(#316)。
    public enum Avatar: Equatable, Sendable {
        /// Tab 裡第一個 Agent 的種類(herdr 的原始值)與 Tab 內最需要處理的狀態(與 Agents 列同樣折算未讀)。
        case agent(kind: String, status: AgentStatus)
        /// 只有終端機：沒有狀態。
        case terminal
    }

    public struct Location: Equatable, Sendable {
        public var hostName: String
        public var workspaceID: String?
        public var workspace: String?
        /// 對話在哪個 ADE(herdr,或主機回報的來源名稱);列表裡只有一種時是 `nil`,不必分辨。
        public var source: String?

        public init(hostName: String, workspaceID: String? = nil, workspace: String? = nil, source: String? = nil) {
            self.hostName = hostName
            self.workspaceID = workspaceID
            self.workspace = workspace
            self.source = source
        }
    }

    public var host: HostSelection
    /// Tab id;沒有 Tab 的 pane 是 pane id。
    public var key: String
    public var title: String
    public var target: Target
    public var avatar: Avatar
    /// Tab 名稱(#475):人取的名稱,沒有時「Tab N」;沒有 Tab 的 pane 是 `nil`。標題沒有名稱時用 Agent 標題,所以另外帶。
    public var tabName: String?
    /// 搜尋比對用的字(#501):Tab 裡每個 Agent 的聊天標題。Tab 取了名稱時標題是那個名稱,Agent 標題仍要找得到這個 Tab。
    public var searchTerms: [String]
    /// 聊天列第一行的標題(#502):Tab 裡第一個 Agent 的聊天標題(多個時加「+N」),只有終端機時是程式名。
    /// 與 `title` 不同:Tab 取了名稱時 `title` 是那個名稱,這裡仍是內容標題(名稱顯示在第二行)。
    public var contentTitle: String
    /// 列上時間、預覽、用量與離開期間用的代表 Agent(Tab 裡第一個 Agent,與頭像同一個);沒有 Agent 時 `nil`。
    public var agent: AgentRow?
    /// Tab 底下所有 Agent 的 session(長按選單的釘選與靜音作用在全部);沒有 Agent 或 Agent 沒有 session 時是空的。
    public var chatSessionIDs: [String]
    /// Tab 裡有 Agent 有新回覆(「未讀」的規則,#41)。
    public var hasNewReply = false
    /// Tab 裡有聊天被使用者自己標成未讀(#1721)。
    public var isMarkedUnread = false
    /// Tab 裡需要你(`effectiveStatus == .blocked`)的 Agent 的 pane(「需要你」段落用,#531)。
    public var blockedPaneIDs: [String]
    /// Tab 裡所有 pane(含終端機):這些 pane 的聊天都算在這一列所在的分頁。
    package var paneIDs: [String] = []
    /// 只有終端機的列:Pane 裡指令的工作中／閒置(#1011);有 Agent、主機沒提供時為 `nil`。
    public var shellActivity: ShellActivity?
    /// 單一列表(#1224)第二行用:所在主機的名稱與 Workspace(投影時填入;沒填就不畫位置行)。
    public var location: Location?
    /// 釘選時間(#1226):這個 Tab 底下所有 Agent 的聊天都已釘選才有值(取最晚的那一個,即「整個 Tab 釘上」的時間);否則 `nil`。
    public var pinnedAt: Date?

    public var id: String { "\(host.storedValue)/\(key)" }
    /// 沒有 Workspace 與 Tab 的對話。
    public var isStandalone: Bool { agent?.isStandalone == true }
    /// 這一列在哪個分頁(#1739):看代表 Agent 的種類;只有終端機的列在聊天。
    public var listKind: ChatListKind { ChatListKind(botKind) }
    /// Bot 分頁第二行的種類;聊天分頁的列是 `nil`。
    var botKind: BotChatKind?

    /// 「在新視窗開啟」要開的內容。
    public struct WindowOpening: Equatable, Sendable {
        public var isTerminal: Bool
        public var paneID: String
        public var title: String

        public init(isTerminal: Bool, paneID: String, title: String) {
            self.isTerminal = isTerminal
            self.paneID = paneID
            self.title = title
        }
    }

    /// 在新視窗開啟:有 Agent 就開第一個 Agent 的聊天(多 pane 的 Tab 沒有版面圖視窗,`WindowGroup(for: PaneWindow.self)` 只能開單一 pane);
    /// 只有終端機的單一 pane 開它的 Pane 終端機;多個終端機沒有主要 pane,不提供。
    public var newWindowOpening: WindowOpening? {
        if let agent { return WindowOpening(isTerminal: false, paneID: agent.paneID, title: agent.title) }
        if case .pane(let route) = target { return WindowOpening(isTerminal: true, paneID: route.paneID, title: title) }
        return nil
    }

    public init(
        host: HostSelection, key: String, title: String, target: Target, avatar: Avatar = .terminal, tabName: String? = nil,
        searchTerms: [String] = [], contentTitle: String? = nil, agent: AgentRow? = nil, chatSessionIDs: [String] = [],
        pinnedAt: Date? = nil, blockedPaneIDs: [String] = [], shellActivity: ShellActivity? = nil
    ) {
        self.pinnedAt = pinnedAt
        self.shellActivity = shellActivity
        self.chatSessionIDs = chatSessionIDs
        self.blockedPaneIDs = blockedPaneIDs
        self.contentTitle = contentTitle ?? title
        self.agent = agent
        self.tabName = tabName
        self.searchTerms = searchTerms
        self.host = host
        self.key = key
        self.title = title
        self.target = target
        self.avatar = avatar
    }
}

/// Agent 以外的 pane(shell、build、`npm run dev`):點了開它的 Pane 終端機(#37 故事 14、G3)。
public struct TerminalRow: Identifiable, Equatable, Sendable {
    public var host: HostSelection
    public var paneID: String
    /// 程式名與資料夾，以「 · 」連接。
    public var subtitle: String
    /// 程式名(終端機畫面的標題)。
    public var program: String

    public var id: String { "\(host.storedValue)/\(paneID)" }
    public var route: ChatRoute { ChatRoute(host: host, paneID: paneID) }

    public init(host: HostSelection, paneID: String, subtitle: String, program: String) {
        self.host = host
        self.paneID = paneID
        self.subtitle = subtitle
        self.program = program
    }
}

extension AgentListProjection {
    /// 列表出現時預讀聊天快取的對象(#356):畫面上 Spaces 由上而下前 `limit` 個有 Agent 的 Tab,取各 Tab 的代表聊天。
    public static func prefetchRoutes(from sections: [SpacesSection], limit: Int) -> [ChatRoute] {
        Array(sections.lazy.flatMap(\.tabs).compactMap { tab in tab.agent.map { ChatRoute(host: tab.host, paneID: $0.paneID) } }.prefix(limit))
    }

    /// Spaces 檢視(#275):每台主機(順序同合併列表)的每個 workspace(依主機上的順序)一段，段內每個 Tab 一列(依 Tab 順序)。
    /// 沒有任何 pane 的 workspace 不出現。Spaces 檢視沒有釘選。
    /// - Parameter visible: 目前開著的聊天(頭像狀態的未讀折算與 Agents 列相同)。
    /// - Parameter query: 搜尋(#391、#501、#1706):見 `filter`。空白時不篩選。
    package static func spacesSections(sources: [Source], visible: Set<ChatRoute> = [], query: String = "") -> [SpacesSection] {
        filter(allSpacesSections(sources: sources, visible: visible), query: query)
    }

    /// 套用搜尋(#391、#1706):主機名稱、workspace、Tab 名稱、Tab 裡的 Agent 標題與列上的最後一句;
    /// 每個詞都要找得到,可以分散在不同欄位(`ChatSearch`)。一個 Tab 都沒留下的段落不出現。
    /// 基礎投影 `allSpacesSections` 只算一次,「依主機篩選」與「所有主機」兩種結果各自在它上面過濾(#583)。
    package static func filter(_ sections: [SpacesSection], query: String) -> [SpacesSection] {
        let terms = ChatSearch.terms(query)
        guard !terms.isEmpty else { return sections }
        return sections.compactMap { section in
            var section = section
            section.tabs = section.tabs.filter { tab in
                // 列上顯示的最後一句;「等你回覆」是畫面文字,不比對。
                var last: String?
                if case .message(let text, _) = tab.agent?.preview { last = text }
                return ChatSearch.matches(
                    terms, in: [section.workspace, section.hostName, tab.title, tab.tabName, last] + tab.searchTerms.map { Optional($0) })
            }
            return section.tabs.isEmpty ? nil : section
        }
    }

    package static func allSpacesSections(sources: [Source], visible: Set<ChatRoute>) -> [SpacesSection] {
        sources.flatMap { source -> [SpacesSection] in
            guard let snapshot = source.snapshot else { return [] }
            var workspaceIDs = snapshot.workspaces.sorted { $0.number < $1.number }.map(\.id)
            for id in snapshot.agents.compactMap(\.workspaceID) + snapshot.panes.map(\.workspaceID) where !workspaceIDs.contains(id) {
                workspaceIDs.append(id)
            }
            // 先依 workspace 分組一次,各段只拿自己的 agent、pane 與 Tab(#583)。
            let agentsByWorkspace = Dictionary(grouping: snapshot.agents, by: \.workspaceID)
            let panesByWorkspace = Dictionary(grouping: snapshot.panes, by: \.workspaceID)
            let tabsByWorkspace = Dictionary(grouping: snapshot.tabs, by: \.workspaceID)
            let labels = Dictionary(snapshot.workspaces.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
            let sections = workspaceIDs.compactMap { workspaceID -> SpacesSection? in
                let tabs = spacesTabs(
                    workspaceID: workspaceID, source: source, agents: agentsByWorkspace[workspaceID] ?? [],
                    panes: panesByWorkspace[workspaceID] ?? [], snapshotTabs: tabsByWorkspace[workspaceID] ?? [], visible: visible)
                guard !tabs.isEmpty else { return nil }
                let agent = agentsByWorkspace[workspaceID]?.first
                let label = labels[workspaceID].flatMap { $0 } ?? agent.map(AgentRowText.workspaceName) ?? workspaceID
                let located = tabs.map { tab -> SpacesTab in
                    var tab = tab
                    tab.location = SpacesTab.Location(hostName: source.name, workspaceID: workspaceID, workspace: label, source: HostADEs.herdrLabel)
                    return tab
                }
                return SpacesSection(
                    host: source.host, hostName: source.name, hostIcon: source.icon, workspaceID: workspaceID, workspace: label, tabs: located)
            }
            return sections + standaloneSections(source: source, snapshot: snapshot, visible: visible)
        }
    }

    /// 沒有 Workspace 的對話:每則自成一列,依來源名稱分段。
    private static func standaloneSections(source: Source, snapshot: HostSnapshot, visible: Set<ChatRoute>) -> [SpacesSection] {
        let standalone = snapshot.agents.filter { $0.workspaceID == nil }
        var names: [String] = []
        for agent in standalone where !names.contains(AgentRowText.workspaceName(for: agent)) {
            names.append(AgentRowText.workspaceName(for: agent))
        }
        return names.map { name in
            let tabs = standalone.filter { AgentRowText.workspaceName(for: $0) == name }.map { agent -> SpacesTab in
                var tab = paneRow(key: agent.paneID, agents: [agent], siblings: [agent], pane: nil, source: source, visible: visible)
                tab.location = SpacesTab.Location(hostName: source.name, source: name)
                return tab
            }
            return SpacesSection(host: source.host, hostName: source.name, hostIcon: source.icon, workspaceID: nil, workspace: name, tabs: tabs)
        }
    }

    /// 沒有 Tab 的一列(herdr 沒回報 Tab 的 pane,或其他來源的對話)。
    private static func paneRow(
        key: String, agents: [Agent], siblings: [Agent], pane: Pane?, source: Source, visible: Set<ChatRoute>
    ) -> SpacesTab {
        let host = source.host
        let title = agents.first.map { AgentRowText.title(for: $0, siblings: siblings) }
            ?? pane.map { TerminalRow(pane: $0, host: host, hostLabel: nil).program } ?? ""
        var row = SpacesTab(
            host: host, key: key, title: title, target: .pane(ChatRoute(host: host, paneID: key)),
            avatar: avatar(for: agents, source: source, visible: visible),
            searchTerms: agents.map { AgentRowText.title(for: $0, siblings: siblings) },
            agent: agents.first.map { representative($0, siblings: siblings, source: source, visible: visible) },
            chatSessionIDs: agents.compactMap(\.sessionID),
            pinnedAt: pinnedAt(of: agents.compactMap(\.sessionID), in: source.preferences),
            blockedPaneIDs: agents.filter { $0.effectiveStatus == .blocked }.map(\.paneID),
            shellActivity: agents.isEmpty ? pane.flatMap { shellActivity(of: [$0]) } : nil)
        row.botKind = agents.first?.botKind
        row.paneIDs = [key]
        markReadState(&row, agents: agents, source: source, visible: visible)
        return row
    }

    /// 一個 workspace 的 Tab 列：herdr 回報的 Tab(有 pane 的才列),加上沒有 Tab 的 pane(各自一列)。
    private static func spacesTabs(
        workspaceID: String, source: Source, agents: [Agent], panes initialPanes: [Pane], snapshotTabs: [Tab], visible: Set<ChatRoute>
    ) -> [SpacesTab] {
        let host = source.host
        var panes = initialPanes
        let agentByPane = Dictionary(agents.map { ($0.paneID, $0) }, uniquingKeysWith: { first, _ in first })
        // 只出現在 agents 的 pane(舊版 herdr 的 panes 不含 agent)也算。
        for agent in agents where !panes.contains(where: { $0.id == agent.paneID }) {
            panes.append(Pane(id: agent.paneID, workspaceID: workspaceID, tabID: agent.tabID ?? ""))
        }
        func tabID(of pane: Pane) -> String? {
            let id = pane.tabID.isEmpty ? agentByPane[pane.id]?.tabID : pane.tabID
            return id.flatMap { $0.isEmpty ? nil : $0 }
        }
        let tabs = snapshotTabs.sorted { $0.number < $1.number }
        var rows: [SpacesTab] = tabs.enumerated().compactMap { index, tab in
            let tabPanes = panes.filter { tabID(of: $0) == tab.id }
            guard let first = tabPanes.first else { return nil }
            let target: SpacesTab.Target = tabPanes.count == 1
                ? .pane(ChatRoute(host: host, paneID: first.id)) : .layout(workspaceID: workspaceID, tabID: tab.id)
            let tabAgents = tabPanes.compactMap { agentByPane[$0.id] }
            let contents = tabAgents.first.map { agent in
                let title = AgentRowText.title(for: agent, siblings: agents)
                return tabAgents.count > 1 ? "\(title) +\(tabAgents.count - 1)" : title
            } ?? TerminalRow(pane: first, host: host, hostLabel: nil).program
            var row = SpacesTab(
                host: host, key: tab.id, title: tabTitle(tab.label, contents: contents, position: index + 1), target: target,
                avatar: avatar(for: tabAgents, source: source, visible: visible), tabName: tabName(label: tab.label, position: index + 1),
                searchTerms: tabAgents.map { AgentRowText.title(for: $0, siblings: agents) }, contentTitle: contents,
                agent: tabAgents.first.map { representative($0, siblings: agents, source: source, visible: visible) },
                chatSessionIDs: tabAgents.compactMap(\.sessionID),
                pinnedAt: pinnedAt(of: tabAgents.compactMap(\.sessionID), in: source.preferences),
                blockedPaneIDs: tabAgents.filter { $0.effectiveStatus == .blocked }.map(\.paneID),
                shellActivity: tabAgents.isEmpty ? shellActivity(of: tabPanes) : nil)
            row.botKind = tabAgents.first?.botKind
            row.paneIDs = tabPanes.map(\.id)
            markReadState(&row, agents: tabAgents, source: source, visible: visible)
            return row
        }
        let known = Set(tabs.map(\.id))
        for pane in panes where tabID(of: pane).map({ !known.contains($0) }) ?? true {
            rows.append(paneRow(
                key: pane.id, agents: agents.filter { $0.paneID == pane.id }, siblings: agents, pane: pane, source: source, visible: visible))
        }
        return rows
    }

    /// 一個分頁的段落:只留那一種的列,空的段落不出現。
    static func sections(_ sections: [SpacesSection], in kind: ChatListKind) -> [SpacesSection] {
        sections.compactMap { section in
            var section = section
            section.tabs = section.tabs.filter { $0.listKind == kind }
            return section.tabs.isEmpty ? nil : section
        }
    }

    /// 一列的未讀來源:任何一個 Agent 有新回覆、或被使用者標成未讀。
    private static func markReadState(_ row: inout SpacesTab, agents: [Agent], source: Source, visible: Set<ChatRoute>) {
        let states = agents.map { ChatUnread.State(agent: $0, source: source, visible: visible) }
        row.hasNewReply = states.contains(where: \.hasNewReply)
        row.isMarkedUnread = states.contains(where: \.isMarkedUnread)
    }

    /// 一個 Tab 的釘選時間(#1226):沒有 session 的不能釘;全部 session 都釘了才算,取最晚的釘選時間。
    package static func pinnedAt(of sessionIDs: [String], in preferences: ChatPreferences) -> Date? {
        guard !sessionIDs.isEmpty else { return nil }
        let dates = sessionIDs.compactMap { preferences.pinned[$0] }
        return dates.count == sessionIDs.count ? dates.max() : nil
    }

    /// 已釘選組(#1226、ADR-0032):挑出已釘選的 Tab,依釘選時間舊→新(同時間依原本的順序)。
    /// 呼叫端傳入「不受主機篩選」的全部 Tab;這裡不看狀態、不看排序。
    package static func pinnedTabs(from tabs: [SpacesTab]) -> [SpacesTab] {
        tabs.enumerated().compactMap { index, tab in tab.pinnedAt.map { ($0, index, tab) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
            .map(\.2)
    }

    /// 一列裡終端機 Pane 的 shell 活動(#1011):任何一個工作中就是工作中,否則有閒置就是閒置,都沒有資訊是 `nil`。
    private static func shellActivity(of panes: [Pane]) -> ShellActivity? {
        let activities: [ShellActivity] = panes.compactMap(\.shellActivity)
        if activities.contains(.working) { return .working }
        return activities.isEmpty ? nil : .idle
    }

    /// 聊天列的代表 Agent(#502):與 Agents 列同樣的折算(狀態、未讀、離開期間、預覽、用量)。
    private static func representative(_ agent: Agent, siblings: [Agent], source: Source, visible: Set<ChatRoute>) -> AgentRow {
        AgentRow(
            agent: agent, siblings: siblings, preview: source.previews[agent.paneID], host: source.host, label: nil,
            chat: ChatUnread.State(agent: agent, source: source, visible: visible))
    }

    /// Tab 列的頭像(#316):第一個 Agent 的種類;狀態是 Tab 內最需要處理的(需要你 > 工作中 > 未讀 > 閒置),
    /// 每個 Agent 先照 Agents 列的規則折算(`input_pending`、未讀)。沒有 Agent 是終端機頭像。
    private static func avatar(for agents: [Agent], source: Source, visible: Set<ChatRoute>) -> SpacesTab.Avatar {
        guard let first = agents.first else { return .terminal }
        let statuses = agents.map { ChatUnread.State(agent: $0, source: source, visible: visible).displayStatus($0.effectiveStatus) }
        let status = statuses.min { $0.urgencyRank < $1.urgencyRank } ?? .unknown
        return .agent(kind: first.kind, status: status)
    }

    /// Tab 名稱：人取的照原文;沒有名稱或是 herdr 的預設數字名稱(「1」「2」…)時用 Tab 裡的內容
    /// (第一個 Agent 的聊天標題，多個時加「+N」;只有終端機時是程式名);都沒有才是「Tab N」(N 是在 workspace 裡的順序)。
    /// 列上顯示的 Tab 名稱(#475):人取的照原文;沒有名稱或是預設數字名稱時是「Tab N」(N 是在 workspace 裡的順序)。
    package static func tabName(label: String?, position: Int) -> String {
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, !label.allSatisfy(\.isNumber) {
            return label
        }
        return String(localized: "Tab \(position)")
    }

    /// 某個 Pane 在聊天列上的名稱(#893):「workspace · 聊天列第一行」,沿用聊天列(`ChatRowContent`)的規則:
    /// Tab 名稱,沒有名稱時「Tab N」;沒有 Tab 的 pane 是它的內容標題。snapshot 找不到這個 Pane 時 `nil`。
    package static func paneLabel(paneID: String, in snapshot: HostSnapshot) -> String? {
        let sections = allSpacesSections(sources: [Source(host: .demo, label: nil, snapshot: snapshot, previews: [:])], visible: [])
        for section in sections {
            guard let tab = section.tabs.first(where: { $0.agent?.paneID == paneID || $0.blockedPaneIDs.contains(paneID) || $0.target == .pane(ChatRoute(host: .demo, paneID: paneID)) }) else { continue }
            let first = ChatRowContent(tab: tab).lines.first.flatMap { line -> String? in
                if case .title(let text) = line { return text }
                return nil
            }
            return [section.workspace, first].compactMap { $0 }.joined(separator: " · ")
        }
        return nil
    }

    /// 給畫面用的名稱:查不到(沒有快照或 snapshot 沒有這個 Pane)時是白話的「Agent」,不露出 Pane ID。
    package static func displayLabel(paneID: String, in snapshot: HostSnapshot?) -> String {
        snapshot.flatMap { paneLabel(paneID: paneID, in: $0) } ?? String(localized: "Agent")
    }

    /// 一個 Tab 在它的 workspace 裡的順序(1 起算);snapshot 沒有這個 Tab 時 `nil`。
    package static func tabPosition(of tabID: String?, in snapshot: HostSnapshot) -> (tab: Tab, position: Int)? {
        guard let tabID, let tab = snapshot.tabs.first(where: { $0.id == tabID }) else { return nil }
        let siblings = snapshot.tabs.filter { $0.workspaceID == tab.workspaceID }.sorted { $0.number < $1.number }
        guard let index = siblings.firstIndex(where: { $0.id == tabID }) else { return nil }
        return (tab, index + 1)
    }

    package static func tabTitle(_ label: String?, contents: String?, position: Int) -> String {
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, !label.allSatisfy(\.isNumber) {
            return label
        }
        if let contents, !contents.isEmpty { return contents }
        return String(localized: "Tab \(position)")
    }
}

extension TerminalRow {
    /// 副標：程式名(pane 名稱 > 終端機標題;都沒有時「Shell」)與資料夾最後兩段。
    package init(pane: Pane, host: HostSelection, hostLabel: HostLabel?) {
        let program = [pane.label, pane.terminalTitle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? String(localized: "Shell")
        var parts = [program]
        if let folder = pane.cwd.map({ HostPathSyntax.trailingComponents($0, count: 2) }), !folder.isEmpty {
            parts.append(folder)
        }
        if let hostLabel { parts.insert(hostLabel.name, at: 0) }
        self.init(host: host, paneID: pane.id, subtitle: parts.joined(separator: " · "), program: program)
    }
}
