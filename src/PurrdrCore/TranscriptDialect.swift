import Foundation

/// Agent 設定檔的對話紀錄組(ADR-0013):位置規則、slash 選單與 subagent 支援。
/// 對話紀錄的逐行解析由主機服務做(ADR-0024,`conversation.*`),app 不再解析。
/// 沒有這一組的 Agent 沒有可讀的對話紀錄(畫面顯示不支援)。
///
/// 方言是常數表,以 `name` 為身分。
public struct TranscriptDialect: Sendable, Equatable, Hashable {
    public let name: String
    /// 以 session id 定位的位置規則。
    public let locator: TranscriptLocator
    /// 接受路徑參照(integration 以路徑回報,agy)時的位置規則;`nil` 表示只接受 id。
    public let reportedPathLocator: TranscriptLocator?
    public let slashMenu: SlashMenuSource
    /// 有 subagent、workflow 與背景 agents 窗格(Claude Code)。
    public let supportsSubagents: Bool
    /// 主機可能列得出背景 Agent 並只停一個(`agent.background`,purrdr.ios#1722);能不能由主機回答。
    public let listsBackgroundAgents: Bool
    /// 有 status line 的 session 狀態檔可讀(Claude Code,#388)。
    public let readsSessionStatus: Bool

    init(
        name: String, locator: TranscriptLocator, reportedPathLocator: TranscriptLocator? = nil,
        slashMenu: SlashMenuSource = .none, supportsSubagents: Bool = false, readsSessionStatus: Bool = false,
        listsBackgroundAgents: Bool = false
    ) {
        self.listsBackgroundAgents = listsBackgroundAgents
        self.name = name
        self.locator = locator
        self.reportedPathLocator = reportedPathLocator
        self.slashMenu = slashMenu
        self.supportsSubagents = supportsSubagents
        self.readsSessionStatus = readsSessionStatus
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.name == rhs.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }

    /// herdr 回報的 session 參照(`kind` 是 `id` 或 `path`)→ 位置;這種方言不接受該種參照時為 `nil`。
    public func location(kind: String, value: String, cwd: String) -> TranscriptLocation? {
        switch kind {
        case "id": TranscriptLocation(locator: locator, reference: .id(value), cwd: locator.usesProjectFolder ? cwd : "")
        case "path": reportedPathLocator.map { TranscriptLocation(locator: $0, reference: .path(value)) }
        default: nil
        }
    }
}

extension TranscriptDialect {
    /// Claude Code JSONL(§4.1)。
    public static let claude = TranscriptDialect(
        name: "claude", locator: .claude,
        slashMenu: .discovered, supportsSubagents: true, readsSessionStatus: true, listsBackgroundAgents: true
    )

    /// Antigravity(`agy`)的 step JSONL(§4.4)。
    public static let antigravity = TranscriptDialect(
        name: "antigravity", locator: .antigravity,
        reportedPathLocator: .reportedPath(),
        slashMenu: .fixed(SlashMenuSource.antigravityCommands), readsSessionStatus: true, listsBackgroundAgents: true
    )

    /// Codex 的 rollout JSONL(§4.2)。【未實測】
    public static let codex = TranscriptDialect(
        name: "codex", locator: .codex,
        slashMenu: .fixed(SlashMenuSource.codexCommands), listsBackgroundAgents: true
    )

    /// 全部的方言。
    public static let all: [TranscriptDialect] = [.claude, .antigravity, .codex]
}
