import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 方案用量的畫面文字(#743 起沒有單獨的用量頁,圓環卡是 `UsageRingCard`):失敗說明、用量週期名稱、Agent 名稱與模型群組標題。

extension PlanUsageFailure {
    /// 畫面上的說明。
    var text: String {
        switch self {
        case .codexNotFound:
            String(localized: "This host can’t find Codex. Install Codex there first.")
        case .codexNotSignedIn:
            String(localized: "Codex isn’t signed in on this host. Sign in there with the command below.")
        case .codexUnreadableResponse:
            String(localized: "Purrdr couldn’t read Codex’s answer. Updating Codex on the host may help.")
        case .codexTimedOut:
            String(localized: "Codex didn’t answer in time.")
        case .codexRequestFailed(let message):
            String(localized: "Codex couldn’t get plan usage: \(message)")
        case .claudeNotFound:
            String(localized: "This host can’t find Claude Code. Install Claude Code there first.")
        case .claudeNotSignedIn:
            String(localized: "Claude Code isn’t signed in with a Claude plan on this host, so there’s no plan usage to show.")
        case .claudeRequestFailed(let message):
            String(localized: "Claude Code couldn’t get plan usage: \(message)")
        case .claudeHostServiceUpdateRequired:
            String(localized: "Update the host service on this host to see Claude plan usage. The update also puts back any Claude Code settings an older Purrdr changed.")
        case .sourceUsageHostServiceUpdateRequired:
            String(localized: "Update the host service on this host to see plan usage for this chat.")
        case .connection(let shown):
            shown.text
        }
    }
}

extension PlanUsage.Period.Kind {
    /// 用量週期的名稱(畫面與 VoiceOver 共用)。
    var name: LocalizedStringResource {
        switch self {
        case .fiveHour: "5 Hours"
        case .week: "Weekly"
        case .month: "Monthly"
        }
    }
}

extension AgentID {
    /// 產品名稱，不翻譯(取自 Agent 設定檔)。
    package var planUsageName: String {
        displayName ?? canonicalName
    }
}

extension PlanUsage.Group {
    /// 詳細面板的群組標題;只有一個群組(`.general`)時沒有。
    var title: LocalizedStringResource? {
        switch self {
        case .general: nil
        case .gemini: "Gemini Models"
        case .thirdParty: "Third-Party Models"
        }
    }

    var accessibilityKey: String {
        switch self {
        case .general: "general"
        case .gemini: "gemini"
        case .thirdParty: "thirdParty"
        }
    }
}
