import Foundation

/// 從 app 管理主機服務的事件日誌與 Claude Code hook(#784,raychiutw/purrdr.host#138、#128)。HTTPS 主機才有。
public protocol HostLogManaging: Sendable {
    /// `journal.status`:保存期限、用量與容量上限。
    func journalState() async throws -> JournalState
    /// `journal.set_retention`(寫入類):改保存期限，回傳改完後的狀態;`.off` 會關閉日誌並刪掉內容。
    func setJournalRetention(_ retention: JournalRetention) async throws -> JournalState
    /// `journal.clear`(寫入類):清除日誌全部內容;日誌關閉時丟 `HostLogError.journalDisabled`。
    func clearJournal() async throws -> JournalState
    /// `claude_hooks.status`:Claude Code hook 目前有沒有裝。
    func claudeHooksState() async throws -> ClaudeHooksState
    /// `claude_hooks.remove`(寫入類):單獨還原 hook，主機服務其餘功能不受影響。
    func removeClaudeHooks() async throws -> ClaudeHooksState
}

/// 事件日誌的保存期限。
public enum JournalRetention: String, Sendable, CaseIterable, Equatable {
    case days7, days30, days90, forever, off
}

/// 事件日誌的狀態(`journal.status.result`)。
public struct JournalState: Sendable, Equatable {
    /// 主機回報的期限;較新的主機服務才有的值是 `nil`。
    public var retention: JournalRetention?
    public var usedBytes: Int
    public var capacityBytes: Int

    public init(retention: JournalRetention?, usedBytes: Int, capacityBytes: Int) {
        self.retention = retention
        self.usedBytes = usedBytes
        self.capacityBytes = capacityBytes
    }
}

/// Claude Code hook 的安裝狀態(`claude_hooks.status.result`)。
public struct ClaudeHooksState: Sendable, Equatable {
    /// 設定檔裡有 Purrdr 的 hook 項目。
    public var isActive: Bool
    public var claudeFound: Bool
    /// 設定被鎖、不能安裝時的原因(英文，給人看)。
    public var lockedReason: String?

    public init(isActive: Bool, claudeFound: Bool, lockedReason: String? = nil) {
        self.isActive = isActive
        self.claudeFound = claudeFound
        self.lockedReason = lockedReason
    }
}

/// 事件日誌與 Claude Code hook 管理的專屬錯誤。
public enum HostLogError: Error, Equatable, Sendable {
    /// 事件日誌已關閉(`journal_disabled`)。
    case journalDisabled
    /// Claude Code 的設定資料夾不存在(`claude_not_found`)。
    case claudeNotFound
    /// Claude 的 settings.json 不是合法的 JSON 物件(`claude_settings_not_json`)。
    case claudeSettingsNotJSON
    /// 設定檔無法安全修改(`host_write_failed`;訊息是主機服務給的原因)。
    case hostWriteFailed(String)
}
