import Foundation

/// 從 app 管理 Codex 的標題設定(#1014,raychiutw/purrdr.host#229、purrdr.host#ADR-0028)。主機服務要有 `codex_pane_title` 功能。
/// 標題設定含 thread ID 時,主機服務啟動的 Codex 才連共用 daemon,Pane 才有即時狀態與手機核准。
public protocol CodexPaneTitleManaging: Sendable {
    /// `codex_pane_title.status`:目前的設定狀態(唯讀,唯讀裝置也能讀)。
    func codexPaneTitleSetting() async throws -> CodexPaneTitleSetting
    /// `codex_pane_title.install`(寫入類;app 要先取得使用者同意):在 Codex 的設定加上這一項。重複安裝主機不會再改檔案。
    func installCodexPaneTitle() async throws -> CodexPaneTitleInstallOutcome
    /// `codex_pane_title.restore`(寫入類):只移除 Purrdr 加的那一項;不是 Purrdr 加的時主機不動任何檔案。
    func restoreCodexPaneTitle() async throws -> CodexPaneTitleRestoreOutcome
}

/// Codex 標題設定的現況(`codex_pane_title` 回應的 `setting`)。
public struct CodexPaneTitleSetting: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// 標題項目已含 thread ID。
        case enabled
        /// 還沒有(可以開啟)。
        case notEnabled
        /// 主機上找不到 Codex 的設定資料夾(無法開啟)。
        case codexNotFound
        /// 設定檔讀不了或格式 Purrdr 無法安全修改(開啟會被拒)。
        case configUnreadable
        /// 不認得的值(較新的主機服務才有):當成無法判斷,不當成已開啟。
        case unknown
    }

    public var state: State
    /// 這一項是 Purrdr 加的、而且現在還在:只有這種才能還原。
    public var installedByPurrdr: Bool
    /// Codex 設定檔路徑(在家目錄底下時是相對家目錄、以 / 分隔)。
    public var path: String?

    public init(state: State, installedByPurrdr: Bool, path: String? = nil) {
        self.state = state
        self.installedByPurrdr = installedByPurrdr
        self.path = path
    }
}

/// 開啟的結果。
public struct CodexPaneTitleInstallOutcome: Sendable, Equatable {
    /// 開啟後重新讀到的狀態。
    public var setting: CodexPaneTitleSetting
    /// 已經在跑的 Codex 要重開才會生效。
    public var restartRequired: Bool

    public init(setting: CodexPaneTitleSetting, restartRequired: Bool) {
        self.setting = setting
        self.restartRequired = restartRequired
    }
}

/// 還原的結果。
public struct CodexPaneTitleRestoreOutcome: Sendable, Equatable {
    /// 沒有動檔案時的原因。
    public enum Skipped: Sendable, Equatable {
        /// 安裝紀錄裡沒有(不是 Purrdr 加的)。
        case notInstalledByPurrdr
        /// 加之前就有(使用者自己設的),不移除。
        case userConfigured
        /// 是 Purrdr 加的,但設定裡已經沒有了(使用者自己移除)。
        case alreadyRemoved
        /// 不認得的值(較新的主機服務才有)。
        case unknown
    }

    /// true:Purrdr 加的項目已移除;false:沒有動任何檔案,原因見 `skipped`。
    public var restored: Bool
    public var skipped: Skipped?
    /// 還原後(或沒動時)重新讀到的狀態。
    public var setting: CodexPaneTitleSetting

    public init(restored: Bool, skipped: Skipped?, setting: CodexPaneTitleSetting) {
        self.restored = restored
        self.skipped = skipped
        self.setting = setting
    }
}

/// Codex 標題設定管理的專屬錯誤。
public enum CodexPaneTitleError: Error, Equatable, Sendable {
    /// Codex 的設定資料夾不存在(`codex_pane_title_config_not_found`)。
    case configNotFound
    /// 設定檔不是合法的 TOML、或標題項目的寫法無法安全修改,檔案原封不動(`codex_pane_title_config_unsafe`)。
    case configUnsafe
    /// 沒有權限寫設定檔(`codex_pane_title_permission_denied`)。
    case permissionDenied
    /// 其他失敗(`codex_pane_title_failed`;訊息是主機服務給的安全摘要)。
    case failed(String)
    /// 寫入主機失敗(`host_write_failed`;訊息是主機服務給的原因)。
    case hostWriteFailed(String)
}
