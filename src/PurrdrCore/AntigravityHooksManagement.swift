import Foundation

/// 從 app 管理主機服務的 Antigravity 手機核准 hook(#970,raychiutw/purrdr.host#207)。主機服務要有 `antigravity_approval` 功能。
public protocol AntigravityHooksManaging: Sendable {
    /// `antigravity_hooks.status`:hook 目前有沒有裝(唯讀裝置也能讀)。
    func antigravityHooksState() async throws -> AntigravityHooksState
    /// `antigravity_hooks.install`(寫入類;要先取得使用者同意):安裝 hook。設定被鎖時不安裝，回帶 `lockedReason` 的狀態。
    func installAntigravityHooks() async throws -> AntigravityHooksState
    /// `antigravity_hooks.remove`(寫入類):單獨還原 hook，主機服務其餘功能不受影響。
    func removeAntigravityHooks() async throws -> AntigravityHooksState
}

/// Antigravity hook 的安裝狀態(`antigravity_hooks.status.result`)。
public struct AntigravityHooksState: Sendable, Equatable {
    /// `hooks.json` 裡有啟用的 Purrdr hook。
    public var isActive: Bool
    /// Antigravity 的設定資料夾存在(執行過一次才有)。
    public var antigravityFound: Bool
    /// 設定被鎖、不能安裝時的原因(英文，給人看)。
    public var lockedReason: String?

    public init(isActive: Bool, antigravityFound: Bool, lockedReason: String? = nil) {
        self.isActive = isActive
        self.antigravityFound = antigravityFound
        self.lockedReason = lockedReason
    }
}

/// Antigravity hook 管理的專屬錯誤。
public enum AntigravityHooksError: Error, Equatable, Sendable {
    /// Antigravity 的設定資料夾不存在(`antigravity_not_found`)。
    case antigravityNotFound
    /// `hooks.json` 不是合法的 JSON 物件(`antigravity_settings_not_json`)。
    case antigravitySettingsNotJSON
    /// 設定檔無法安全修改(`host_write_failed`;訊息是主機服務給的原因)。
    case hostWriteFailed(String)
}
