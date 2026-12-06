import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機 tab 總頁的主機服務(#290)、已配對裝置(#291)與 Claude Code hook(#784)model(spec #281;只有已配對的 HTTPS 主機)。
@MainActor
final class HostStatusModels {
    let hostService: HostServiceStatusModel?
    let pairedDevices: PairedDevicesModel?
    let claudeHooks: ClaudeHooksSettingsModel?
    let antigravityHooks: AntigravityHooksSettingsModel?
    let codexTitle: CodexPaneTitleSettingsModel?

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
    }

    /// 下拉重新整理:兩個都重讀。
    func refresh() async {
        await hostService?.refresh()
        await pairedDevices?.load()
        await claudeHooks?.refresh()
        await antigravityHooks?.refresh()
        await codexTitle?.refresh()
    }
}
