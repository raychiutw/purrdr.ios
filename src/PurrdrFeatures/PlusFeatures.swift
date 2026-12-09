import SwiftUI

/// Purrdr Plus 包含的功能(#323):已訂閱頁逐項列出,只是說明、不可點(ADR-0030)。
enum PlusFeature: String, CaseIterable, Identifiable {
    case notifications
    case hostSync
    case devices

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .notifications: "bell.badge"
        case .hostSync: "arrow.triangle.2.circlepath"
        case .devices: "iphone"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .notifications: "Notifications"
        case .hostSync: "Host Sync"
        case .devices: "Notification Devices"
        }
    }

    /// 說明文字;已訂閱的主機同步多一句去哪開啟。
    func detail(subscribed: Bool) -> LocalizedStringKey {
        switch self {
        case .notifications: "Get notified when an agent needs you, finishes, or may be stuck"
        case .hostSync:
            subscribed
                ? "Sync your hosts between your devices. Turn it on in Account."
                : "Sync your hosts between your devices"
        case .devices: "Rename or turn off the devices that get notifications"
        }
    }

}

/// 功能列尾的目前狀態,取自通知開啟的主機數與通知裝置數。
struct PlusFeatureStatus: Equatable {
    var notifyingHostCount: Int
    /// 還沒讀到清單時是 `nil`。
    var deviceCount: Int?

    func value(for feature: PlusFeature) -> String? {
        switch feature {
        case .notifications:
            notifyingHostCount == 0 ? String(localized: "Off") : String(localized: "\(notifyingHostCount) hosts")
        case .hostSync:
            nil
        case .devices:
            deviceCount.map { String(localized: "\($0) devices") }
        }
    }
}

/// 付費牆要的功能列資料(由設定 tab 的 Purrdr Plus 頁提供)。
///
/// 功能列只是說明、沒有目的頁(ADR-0030):通知在主機詳細頁設定,通知裝置與主機同步只從帳號頁進。
struct PlusFeatureLinks {
    var status: PlusFeatureStatus
}
