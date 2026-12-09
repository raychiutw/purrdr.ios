import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// Agent 設定的呈現規則(#1148、ADR-0020 補遺):只決定「畫面怎麼顯示」,不動同意規則與 `AgentIntegrationModel` 狀態機。
enum AgentSetupPresentation {
    /// Agent 列表列是否標示「需要設定」:已啟用、偵測到,且整合沒裝或剛裝失敗。
    /// 沒啟用、沒偵測到、還在偵測、讀不到或安裝中都不標示(與詳細頁整合列的出現條件一致)。
    static func needsSetup(_ row: HostAgentSettingsModel.Row, status: AgentIntegrationStatus) -> Bool {
        guard row.isEnabled, row.detection == .detected else { return false }
        switch status {
        case .needsInstall, .failed: return true
        case .unknown, .fine, .installing, .installed: return false
        }
    }
}

extension AgentSetupPresentation {
    /// Agent 列表列右側的狀態徽章(W2):優先序「需要設定」>「沒偵測到」>「已停用」;都不是就沒有徽章(顯示「Details」)。
    enum Badge: Equatable {
        case needsSetup
        case notDetected
        case turnedOff
    }

    static func badge(_ row: HostAgentSettingsModel.Row, status: AgentIntegrationStatus?) -> Badge? {
        if let status, needsSetup(row, status: status) { return .needsSetup }
        if row.detection == .notDetected { return .notDetected }
        if !row.isEnabled { return .turnedOff }
        return nil
    }
}

/// Agent 整合安裝的說明文字,全 app 唯一來源(#1148):聊天卡片、提問／核准卡的入口、設定頁整合列共用。
/// 文字給不熟悉技術的人看:一句一事,不解釋原理。
enum AgentIntegrationCopy {
    /// 說明出現的地方。
    enum Context {
        /// 聊天讀不到對話。
        case chatUnreadable
        /// 提問或核准只能到終端機回答。
        case terminalAnswer
        /// 設定頁的整合列。
        case settings
    }

    static func setUpTitle(agentName: String) -> String {
        String(localized: "Set Up \(agentName)")
    }

    /// 還沒裝時的說明;`canInstall` 為 false(唯讀裝置)時改說明只能看。
    static func explanation(_ context: Context, agentName: String, canInstall: Bool) -> String {
        if canInstall {
            switch context {
            case .chatUnreadable:
                return String(localized: "Purrdr can’t show this chat yet. Allow Purrdr to set up \(agentName) on the host.")
            case .terminalAnswer:
                return String(localized: "To answer questions here, allow Purrdr to set up \(agentName) on the host.")
            case .settings:
                return String(localized: "Allow Purrdr to set up \(agentName) on the host so its chats show up here.")
            }
        }
        switch context {
        case .chatUnreadable:
            return String(localized: "Purrdr can’t show this chat yet. This device can only look, so set it up from a device that can make changes.")
        case .terminalAnswer, .settings:
            return String(localized: "This device can only look, so set it up from a device that can make changes.")
        }
    }

    /// 裝好後:請在主機上重開 Agent。
    static func restart(_ context: Context, agentName: String) -> String {
        switch context {
        case .chatUnreadable:
            return String(localized: "Close \(agentName) on the host, then open it again. This chat shows up when it’s back.")
        case .terminalAnswer:
            return String(localized: "Close \(agentName) on the host, then open it again. Questions can be answered here after that.")
        case .settings:
            return String(localized: "Set up. Close \(agentName) on the host and open it again.")
        }
    }
}
