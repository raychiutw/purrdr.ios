import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機詳細頁的主機服務(#290)、已配對裝置(#291)與 Claude Code hook(#784)model(spec #281;已存且已確認的主機都有,含 SSH 橋接)。
@MainActor
final class HostStatusModels {
    let hostService: HostServiceStatusModel?
    let pairedDevices: PairedDevicesModel?
    let claudeHooks: ClaudeHooksSettingsModel?
    let antigravityHooks: AntigravityHooksSettingsModel?
    let codexTitle: CodexPaneTitleSettingsModel?
    /// 主機設定項的登記表(#1020):新增設定項時只在 init 加進這裡,重讀與補讀自動涵蓋。
    let settings: HostSettingModels

    /// 移除主機只剩首頁最底的入口(#742),已配對裝置不再帶移除動作。
    init(
        connection: any HostConnection, hostName: String = "", appEnvironment: AppEnvironment = .production,
        possibleOrphan: @escaping @MainActor () -> Bool = { false }, acknowledgeOrphan: @escaping @MainActor () -> Void = {}
    ) {
        hostService = (connection as? any HostConnection & HostServiceManaging).map { HostServiceStatusModel(connection: $0, appEnvironment: appEnvironment) }
        pairedDevices = (connection as? any PairedDevicesManaging).map { PairedDevicesModel(host: $0, hostName: hostName, possibleOrphan: possibleOrphan, acknowledgeOrphan: acknowledgeOrphan) }
        claudeHooks = (connection as? any HostConnection & ClaudeHooksManaging).map { ClaudeHooksSettingsModel(connection: $0) }
        antigravityHooks = (connection as? any HostConnection & AntigravityHooksManaging).map { AntigravityHooksSettingsModel(connection: $0) }
        codexTitle = (connection as? any HostConnection & CodexPaneTitleManaging).map { CodexPaneTitleSettingsModel(connection: $0) }
        var registered: [any HostSettingModel] = []
        if let claudeHooks { registered.append(claudeHooks) }
        if let antigravityHooks { registered.append(antigravityHooks) }
        if let codexTitle { registered.append(codexTitle) }
        settings = HostSettingModels(registered)
    }

    /// 下拉重新整理:兩個都重讀。
    func refresh() async {
        await hostService?.refresh()
        await pairedDevices?.load()
        await settings.refreshAll()
    }
}
