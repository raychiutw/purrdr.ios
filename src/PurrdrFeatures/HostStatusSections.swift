import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機詳細頁的主機服務(#290)、已配對裝置(#291)model(spec #281;已存且已確認的主機都有,含 SSH 橋接)。
@MainActor
final class HostStatusModels {
    let hostService: HostServiceStatusModel?
    let pairedDevices: PairedDevicesModel?

    /// 移除主機只剩首頁最底的入口(#742),已配對裝置不再帶移除動作。
    init(
        connection: any HostConnection, readOnly: ReadOnlyDeviceTracker = ReadOnlyDeviceTracker(), hostName: String = "", appEnvironment: AppEnvironment = .production,
        possibleOrphan: @escaping @MainActor () -> Bool = { false }, acknowledgeOrphan: @escaping @MainActor () -> Void = {},
        onHostServiceUpdated: @escaping @MainActor (String) async -> Void = { _ in }
    ) {
        hostService = (connection as? any HostConnection & HostServiceManaging).map { HostServiceStatusModel(connection: $0, appEnvironment: appEnvironment, onUpdated: onHostServiceUpdated) }
        pairedDevices = (connection as? any PairedDevicesManaging).map { PairedDevicesModel(host: $0, readOnly: readOnly, hostName: hostName, possibleOrphan: possibleOrphan, acknowledgeOrphan: acknowledgeOrphan) }
    }

    /// 下拉重新整理:兩個都重讀。
    func refresh() async {
        await hostService?.refresh()
        await pairedDevices?.load()
    }
}
