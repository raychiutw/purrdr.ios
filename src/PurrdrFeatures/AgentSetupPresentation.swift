import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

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
