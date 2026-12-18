import Foundation

/// Claude Code 對話中的權限模式(#306、#383)。
///
/// 與新增聊天的 `ClaudePermissionMode`(啟動參數)不同:這是**執行中**的狀態。目前值、可選項與切換都由主機服務負責
/// (`agent.controls`、`agent.controls.switch`,ADR-0037):app 不讀畫面、不送 Shift+Tab。
public enum AgentPermissionMode: String, CaseIterable, Sendable {
    /// 每個動作都詢問(Claude 稱 manual／default;畫面上沒有模式標示)。
    case normal
    case acceptEdits
    case plan
    /// 略過權限(完全不詢問)。啟動時沒開就按不出來。
    case bypassPermissions
    /// 自動模式(由分類器代為核准)。要主機開啟才在輪替裡。
    case auto
    /// 不詢問、未預先允許的一律拒絕。只會從啟動參數或設定進入,Shift+Tab 輪替不會到,所以只顯示、不能切換。
    case dontAsk

    /// 可以用 Shift+Tab 切到。
    public var isSwitchable: Bool { self != .dontAsk }

    /// 對話紀錄裡 `permissionMode` 欄位的值(Claude Code 寫 `default`、`acceptEdits`、`plan`、`auto`、
    /// `dontAsk`、`bypassPermissions`;也容許 `manual`、`bypass`)。不認得回 `nil`。
    public init?(transcriptValue: String) {
        switch transcriptValue {
        case "default", "manual", "normal": self = .normal
        case "acceptEdits": self = .acceptEdits
        case "plan": self = .plan
        case "bypassPermissions", "bypass": self = .bypassPermissions
        case "auto": self = .auto
        case "dontAsk": self = .dontAsk
        default: return nil
        }
    }
}
