import Foundation

/// 主機判讀的一項畫面內容(`pane.screen_state`):有文字、畫面上沒有、看不懂、或這個 Agent 沒有這項。
/// 判讀與去重(即時預覽已寫進對話紀錄就是 `absent`)都在主機(ADR-0037),app 只讀欄位、不看畫面文字。
public enum ReportedScreenReading: Equatable, Sendable {
    case text(String)
    /// 畫面上沒有(正常情況)。
    case absent
    /// 畫面看起來有內容但主機看不懂(不猜):app 不顯示,記診斷類別事件。
    case unknown
    /// 這個 Agent 沒有這項。
    case unsupported

    public init(_ wire: HostServiceProtocol.ScreenReading?) {
        guard let wire else { self = .absent; return }
        switch wire.state {
        case .text:
            if let text = wire.text, !text.isEmpty { self = .text(text) } else { self = .unknown }
        case .none: self = .absent
        case .unsupported: self = .unsupported
        // 不認得的狀態(較新的主機)一律當 unknown(協定只增不改)。
        case .unknown, .unrecognized: self = .unknown
        }
    }

    /// 有文字才回字串。
    public var text: String? {
        if case .text(let text) = self { text } else { nil }
    }
}

/// 要主機判讀的畫面項目(`want`)。
public enum ScreenStateItem: Sendable, Equatable, CaseIterable {
    case livePreview
    case suggestion
    /// 背景 agents 窗格(只有 Claude Code;要主機宣告 `pane_screen_agents_status`)。
    case agentsPane
    /// 狀態列與警告(只有 Claude Code;要主機宣告 `pane_screen_agents_status`)。
    case statusBar

    /// 這一項要主機宣告 `pane_screen_agents_status`(而不只是 `pane_screen_state`)。
    public var needsAgentsStatusCapability: Bool { self == .agentsPane || self == .statusBar }
}

/// 主機判讀的結構化項目(背景 agents 窗格、狀態列):有內容、畫面上沒有、看不懂、或這個 Agent 沒有這項。
public enum ReportedStructure<Value: Equatable & Sendable>: Equatable, Sendable {
    case found(Value)
    /// 畫面上沒有(正常情況)。
    case absent
    /// 畫面看起來有內容但主機看不懂(不猜):app 不顯示,記診斷類別事件。
    case unknown
    /// 這個 Agent 沒有這項。
    case unsupported

    /// 有內容才回值。
    public var value: Value? {
        if case .found(let value) = self { value } else { nil }
    }

    /// 由協定狀態與(found 才有的)內容組成;`found` 卻沒有內容視為看不懂。
    init(state: HostServiceProtocol.StructuredReadingState, value: Value?) {
        switch state {
        case .found: self = value.map { .found($0) } ?? .unknown
        case .none: self = .absent
        case .unsupported: self = .unsupported
        // 不認得的狀態(較新的主機)一律當 unknown(協定只增不改)。
        case .unknown, .unrecognized: self = .unknown
        }
    }
}

/// 背景 agents 窗格(行為規格 §4.8),主機讀畫面判讀、app 只讀欄位。
public struct ReportedAgentsPane: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public var id: Int
        public var state: DelegationStatus
        /// `general-purpose`、`fork`、自訂類型名。
        public var kind: String
        public var task: String
        public var elapsedSeconds: Int
        public var tokens: Int?
        /// 這一輪做完了,在等自己開的背景工作(畫面原文);有值時 `elapsedSeconds` 固定是 0,不顯示。
        public var waitingOn: String?

        public init(id: Int, state: DelegationStatus, kind: String, task: String, elapsedSeconds: Int, tokens: Int?, waitingOn: String? = nil) {
            self.id = id
            self.state = state
            self.kind = kind
            self.task = task
            self.elapsedSeconds = elapsedSeconds
            self.tokens = tokens
            self.waitingOn = waitingOn
        }
    }

    public var rows: [Row]
    /// 窗格折疊起來、沒顯示的列數(`↓ N more`)。
    public var hiddenCount: Int

    public init(rows: [Row], hiddenCount: Int = 0) {
        self.rows = rows
        self.hiddenCount = hiddenCount
    }

    init?(_ wire: HostServiceProtocol.AgentsPaneReading) {
        guard let wireRows = wire.rows else { return nil }
        rows = wireRows.enumerated().map { index, row in
            Row(
                id: index, state: DelegationStatus(row.state), kind: row.kind, task: row.task, elapsedSeconds: row.elapsedSeconds,
                tokens: row.tokens, waitingOn: row.waitingOn)
        }
        hiddenCount = wire.hiddenCount ?? 0
    }
}

extension DelegationStatus {
    /// 不認得的列狀態(較新的主機)不判斷完成與否(同委派卡的 `unreported`),不會誤標為完成。
    init(_ wire: HostServiceProtocol.AgentsPaneRowState) {
        switch wire {
        case .running: self = .running
        case .unrecognized: self = .unreported
        case .completed: self = .completed
        case .failed: self = .failed
        }
    }
}

/// Claude Code 輸入框下方的狀態列(#931),主機判讀:逐行原樣,另有收起時顯示的一行摘要與警告。
public struct ReportedStatusBar: Equatable, Sendable {
    public struct Warning: Equatable, Sendable {
        public var isLimit: Bool
        public var text: String

        public init(isLimit: Bool, text: String) {
            self.isLimit = isLimit
            self.text = text
        }
    }

    /// 狀態列的每一行(去掉前後空白,app 不重新排版)。
    public let lines: [String]
    /// 收起時顯示的一行。
    public let summary: String
    public let warning: Warning?
    /// 輸入框下分隔線的下一列到畫面最後一列共幾列(主機數的,含狀態列、bypass 提示與背景 agents 窗格;#1378)。
    /// `nil`:舊版主機沒給或判斷不出——app 不隱藏、也不自己數。
    public let bottomRows: Int?
    /// 主機判讀當下的畫面總列數;與手機終端機的列數相同,`bottomRows` 才適用(#1378)。
    public let screenRows: Int?
    /// 狀態列裡有警告。
    public var hasWarning: Bool { warning != nil }

    public init(lines: [String], summary: String, warning: Warning? = nil, bottomRows: Int? = nil, screenRows: Int? = nil) {
        self.lines = lines
        self.summary = summary
        self.warning = warning
        self.bottomRows = bottomRows.flatMap { $0 >= 1 ? $0 : nil }
        self.screenRows = screenRows.flatMap { $0 >= 1 ? $0 : nil }
    }

    init?(_ wire: HostServiceProtocol.StatusBarReading) {
        guard let lines = wire.lines, let summary = wire.summary else { return nil }
        self.init(
            lines: lines, summary: summary,
            warning: wire.warning.map { Warning(isLimit: $0.kind == .limit, text: $0.text) },
            bottomRows: wire.bottomRows, screenRows: wire.screenRows)
    }
}

/// 一個 Pane 的畫面判讀結果(`pane.screen_state.result`);`want` 沒列的項目是 `nil`。
public struct ReportedScreenState: Equatable, Sendable {
    public var agent: String?
    public var livePreview: ReportedScreenReading?
    public var suggestion: ReportedScreenReading?
    public var agentsPane: ReportedStructure<ReportedAgentsPane>?
    public var statusBar: ReportedStructure<ReportedStatusBar>?

    public init(
        agent: String? = nil, livePreview: ReportedScreenReading? = nil, suggestion: ReportedScreenReading? = nil,
        agentsPane: ReportedStructure<ReportedAgentsPane>? = nil, statusBar: ReportedStructure<ReportedStatusBar>? = nil
    ) {
        self.agent = agent
        self.livePreview = livePreview
        self.suggestion = suggestion
        self.agentsPane = agentsPane
        self.statusBar = statusBar
    }

    public init(_ result: HostServiceProtocol.PaneScreenStateResult) {
        self.init(
            agent: result.agent,
            livePreview: result.livePreview.map { ReportedScreenReading($0) },
            suggestion: result.suggestion.map { ReportedScreenReading($0) },
            agentsPane: result.agentsPane.map { ReportedStructure(state: $0.state, value: ReportedAgentsPane($0)) },
            statusBar: result.statusBar.map { ReportedStructure(state: $0.state, value: ReportedStatusBar($0)) })
    }
}
