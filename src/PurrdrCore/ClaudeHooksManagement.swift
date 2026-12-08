import Foundation

/// 從 app 管理主機服務的 Claude Code hook(#784,raychiutw/purrdr.host#128)。HTTPS 與 SSH 橋接的主機都有。
public protocol ClaudeHooksManaging: Sendable {
    /// `claude_hooks.status`:Claude Code hook 目前有沒有裝。
    func claudeHooksState() async throws -> ClaudeHooksState
    /// `claude_hooks.install`(寫入類):安裝 hook(#989;主機服務隨安裝帶的 hook 沒裝成時的補裝入口)。設定被鎖時不安裝，回帶 `lockedReason` 的狀態。
    func installClaudeHooks() async throws -> ClaudeHooksState
    /// `claude_hooks.remove`(寫入類):單獨還原 hook，主機服務其餘功能不受影響。
    func removeClaudeHooks() async throws -> ClaudeHooksState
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

/// Claude Code hook 管理的專屬錯誤。
public enum ClaudeHooksError: Error, Equatable, Sendable {
    /// Claude Code 的設定資料夾不存在(`claude_not_found`)。
    case claudeNotFound
    /// Claude 的 settings.json 不是合法的 JSON 物件(`claude_settings_not_json`)。
    case claudeSettingsNotJSON
    /// 設定檔無法安全修改(`host_write_failed`;訊息是主機服務給的原因)。
    case hostWriteFailed(String)
}
