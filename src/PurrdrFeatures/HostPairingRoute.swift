import PurrdrCore
import SwiftUI

/// 手機怎麼連到主機的 HTTPS:新增主機引導的配對頁與連線方式表單共用的二選一。
public enum HostPairingRoute: Hashable, Sendable {
    case tailscale
    /// 自己的網域或 IP(家裡的內網 IP 也算)。
    case ownAddress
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

/// 引導裡的二選一:和主機系統一樣,攤開成列尾打勾的勾選列(DESIGN「選擇控制」);表單用系統的 inline Picker。
struct HostPairingRouteChoice: View {
    @Binding var selection: HostPairingRoute

    var body: some View {
        VStack(spacing: 0) {
            row(.tailscale, "Use Tailscale", id: "pairingRoute.tailscale")
            Divider()
            row(.ownAddress, "Your Domain or IP", id: "pairingRoute.ownAddress")
        }
        .guideCard()
    }

    private func row(_ route: HostPairingRoute, _ title: LocalizedStringKey, id: String) -> some View {
        Button {
            selection = route
        } label: {
            HStack {
                Text(title)
                    .foregroundStyle(.palette(.ink))
                Spacer(minLength: 8)
                if selection == route {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.palette(.ink))
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == route ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// 位址或 Port 欄位的值是哪裡來的。
enum PairingFieldSource: Equatable {
    /// 沒人動過:跟著上面那一欄或預設規則走。
    case automatic
    case typed(String)
    /// 掃到、存著或別的頁面帶來的;`followsMethod`:它就是連線方式的預設,換方式時可以換掉。
    case loaded(String, followsMethod: Bool = false)

    func value(or automatic: @autoclosure () -> String) -> String {
        switch self {
        case .automatic: automatic()
        case .typed(let text), .loaded(let text, _): text
        }
    }

    /// 欄位寫回目前顯示的字(聚焦、收鍵盤)不算改過。
    mutating func type(_ text: String, showing current: String) {
        if text != current { self = .typed(text) }
    }

    /// 清空過的欄位在上面那一欄改了之後恢復跟隨。
    mutating func resumeIfCleared() {
        if self == .typed("") { self = .automatic }
    }

    /// HTTPS 欄位沒人動過時的 Port(唯一一份規則):家裡的位址沒有路由器轉送,手機直接連主機監聽的埠。
    static func defaultHTTPSPort(host: String, route: HostPairingRoute) -> Int {
        switch HostReach(host: host) {
        case .tailscale?: 443
        case .sameNetwork?: HostServiceCommand.defaultListenPort
        case .anywhere?, nil: route == .ownAddress ? HostServiceCommand.defaultListenPort : 443
        }
    }
}
