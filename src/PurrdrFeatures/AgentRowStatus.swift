import PurrdrCore

/// Agent 列名稱下的一句狀態(#1486、spec #1483):只說事實,純值,不碰主機,`swift test` 可驗證。
/// 取代舊的徽章(`AgentSetupPresentation.Badge`)與 `AgentExpansionPlan`。
/// 優先序:需要更新主機服務 > 連不上主機 > 設定失敗 > 被主機設定鎖住 > 請在主機上重開 > 另外 N 支裝置也在使用 > 已偵測到／沒找到。
enum AgentRowStatus: Equatable {
    /// 主機服務沒有「啟用 Agent」:開關只改這支手機的選擇。
    case updateHostService
    /// 啟用或停用的請求沒送到主機。
    case requestFailed
    /// 主機上有項目沒裝好。
    case setupFailed
    /// 被主機上的設定鎖住(例如 Claude Code 的 `disableAllHooks`),Purrdr 不能改。
    case locked
    /// 剛裝好設定,已經在跑的 Agent 要重開。
    case restartAgent
    /// 另外還有幾支裝置也在用(不含這支)。
    case otherDevices(Int)
    case detected
    case notFound
    /// 還在偵測或偵測不到結果:不說。
    case none

    /// 這台主機的主機服務有沒有「啟用 Agent」。
    enum HostSupport: Equatable, Sendable {
        case supported
        /// 主機明確沒宣告(太舊)。
        case outdated
        /// 還不知道(連不上、沒有主機服務連線):不提示。
        case unknown
    }

    struct Input {
        var isEnabled: Bool
        var detection: HostAgentSettingsModel.Detection
        var activation: AgentActivation?
        var support: HostSupport
        var requestFailed = false
    }

    static func resolve(_ input: Input) -> AgentRowStatus {
        if input.support == .outdated { return .updateHostService }
        // 以下只看啟用中的:沒啟用的 Agent 不顯示設定內容(spec 使用者故事 25)。
        let activation = input.isEnabled ? input.activation : nil
        // 請求沒送到:啟用或停用都算(停用失敗時本機已關、主機仍啟用,也要能再試)。
        if input.requestFailed { return .requestFailed }
        if let activation, activation.isEnabled {
            if activation.items.contains(where: { $0.state == .failed }) { return .setupFailed }
            if activation.items.contains(where: { $0.state == .locked }) { return .locked }
            if activation.restartRequired { return .restartAgent }
            if activation.otherDeviceCount > 0 { return .otherDevices(activation.otherDeviceCount) }
        }
        switch input.detection {
        case .detected: return .detected
        case .notDetected: return .notFound
        case .checking, .unknown: return .none
        }
    }

    /// 這一句旁邊有沒有「再試一次」(再試一次 = 再送一次啟用)。
    var offersRetry: Bool { self == .setupFailed || self == .requestFailed }

    /// 失敗時給使用者在主機上自己補救的指令。
    var showsManualCommand: Bool { self == .setupFailed }
}
