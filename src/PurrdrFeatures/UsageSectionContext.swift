import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 用量區的環境(#389):面板與主機 tab 取得用量區 model 與「啟用用量顯示」導向的同意流程。
/// 由 `TopNavigationView` 依 `HostsModel` 設定;沒設定(預覽)時不顯示用量區。
struct UsageSectionContext {
    var display: UsageDisplaySetting
    /// 最後一個是查誰的帳號(其他對話來源的聊天查那段對話的)。
    var section: @MainActor (HostSelection, [AgentID], Bool, PlanUsageAccount) -> UsageSectionModel
    var planUsage: @MainActor (HostSelection, AgentID?) -> PlanUsageModel
}

extension EnvironmentValues {
    @Entry var usageSections: UsageSectionContext?
    /// 對話所在的主機(面板的用量區用)。
    @Entry var usageHost: HostSelection?
    /// 開用量頁(聊天面板的入口)。
    @Entry var openAllUsage: OpenAllUsageAction?
    /// 開某台主機的 Agent 頁(聊天面板「開啟用量讀取」,#1267)。
    @Entry var openAgentSettings: OpenAgentSettingsAction?
}

/// 開某台已存主機的 Agent 頁的動作。
struct OpenAgentSettingsAction {
    let open: @MainActor (UUID) -> Void

    @MainActor func callAsFunction(_ host: UUID) { open(host) }
}

/// 開所有主機用量頁的動作;包成型別，環境值不直接存 closure。
struct OpenAllUsageAction {
    let open: @MainActor () -> Void

    @MainActor func callAsFunction() { open() }
}

extension UsageSectionContext {
    init(hosts: HostsModel) {
        self.init(
            display: hosts.usageDisplay,
            section: { hosts.member(for: $0).usageSection(agents: $1, detectsInstallation: $2, account: $3) },
            planUsage: { hosts.screens.planUsage(host: $0, agent: $1) })
    }
}

extension AgentID {
    /// 用量條上的短名稱(Claude · 5 小時)。
    package var planUsageShortName: String {
        AgentHostCapabilities.planUsageAgents.contains(self) ? planUsageCopy.shortName : planUsageName
    }

    /// 聊天 Agent 種類(herdr 回報的 `kind`)對應的用量 Agent;沒有方案用量的種類不顯示用量區。
    /// 其他對話來源的聊天只有 `hasSourceChatUsage` 的種類。
    static func planUsageAgent(agentKind: String?, fromSource: Bool) -> AgentID? {
        let agent = agentKind.map(AgentID.init(herdrName:))
        return agent.flatMap { AgentHostCapabilities.planUsageAgents.contains($0) && (!fromSource || $0.hasSourceChatUsage) ? $0 : nil }
    }
}

extension PlanUsage.Period.Kind {
    var accessibilityKey: String {
        switch self {
        case .fiveHour: "fiveHour"
        case .week: "week"
        case .month: "month"
        }
    }
}
