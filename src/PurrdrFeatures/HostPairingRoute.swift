import PurrdrCore
import SwiftUI

/// 手機怎麼連到主機的 HTTPS:新增主機引導的配對頁與連線方式表單共用的二選一。
public enum HostPairingRoute: Hashable, Sendable {
    case tailscale
    /// 自己的網域或 IP(家裡的內網 IP 也算)。
    case ownAddress

    /// 依已經知道的位址先選好;看不出來(例如單一名稱)是 `nil`,維持原本的選擇。
    static func suggested(for address: HostServiceAddress) -> HostPairingRoute? {
        if HostReach(host: address.hostName) == .tailscale { return .tailscale }
        guard let own = try? HostOwnAddress(address.hostName), own.scope != .singleName else { return nil }
        return .ownAddress
    }
}

/// 位址欄位旁的提醒。
enum HostOwnAddressText {
    static func problem(_ problem: HostOwnAddress.Problem) -> String {
        switch problem {
        case .invalid: String(localized: "Enter only an IP address or a name, like 192.168.1.20 or home.example.com.")
        case .tailscale: String(localized: "This is a Tailscale address. Choose “Use Tailscale” instead.")
        }
    }
}

/// 最大字級時分段控制會截字,改用系統選單。
struct HostPairingRoutePicker: View {
    @Binding var route: HostPairingRoute
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private var picker: some View {
        Picker("How to Connect", selection: $route) {
            Text("Use Tailscale").tag(HostPairingRoute.tailscale)
            Text("Your Domain or IP").tag(HostPairingRoute.ownAddress)
        }
        .accessibilityIdentifier("pairingRoute")
    }
}
