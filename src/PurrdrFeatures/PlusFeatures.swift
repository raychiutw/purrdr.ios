import SwiftUI

/// Purrdr Plus 包含的功能(#323):已訂閱頁逐項列出,點了到帳號頁對應設定。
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

    /// 只有通知裝置能點進去;通知與主機同步只是說明(通知開關在各主機的通知頁,主機同步在帳號頁)。
    var isInteractive: Bool { self == .devices }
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

/// 付費牆要的功能列資料與點擊去向(由帳號頁或頂層導覽提供)。
///
/// 功能列點了往右 push 對應的頁面(#619,列尾 > 一律 push):不關付費牆、不換成帳號 sheet。
struct PlusFeatureLinks {
    var status: PlusFeatureStatus
    /// 一項功能的目的頁;`nil` 時功能列只是說明(設定 tab 的 Purrdr Plus 頁:通知裝置只有帳號頁一個父路由,#852)。
    var destination: ((PlusFeature) -> AnyView)?
}

/// Plus 功能列推入的頁面:通知裝置。帳號頁與從頂層開的付費牆共用。
/// 通知列只顯示狀態、不推頁(通知在設定 tab 的主機詳細頁設定,#742),所以只有通知裝置有目的頁。
struct PlusFeatureDestination: View {
    let feature: PlusFeature
    let pushDevices: PushDevicesModel?
    let canRename: Bool

    var body: some View {
        if feature == .devices, let pushDevices {
            PushDevicesView(model: pushDevices, canRename: canRename)
        }
    }
}
