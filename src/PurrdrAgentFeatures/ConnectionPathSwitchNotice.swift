import Foundation
import PurrdrCore

/// 主機自動換了連線路徑時給使用者的一句說明(#980)。目前只在「離開中繼模式」時提示;
/// 其他連線方式之間換路維持原本的靜默行為。
package enum ConnectionPathSwitchNotice {
    /// - Parameters:
    ///   - previous: 換路前的連線方式。
    ///   - current: 換路後的連線方式。
    ///   - reason: 換路前那條路徑的失敗原因(可能不知道)。
    /// - Returns: 不需要提示時 `nil`。
    package static func text(
        from previous: HostConfiguration.ConnectionMethod, to current: HostConfiguration.ConnectionMethod, reason: (any Error)?
    ) -> String? {
        guard previous == .relay, current != .relay else { return nil }
        let title = displayName(of: current)
        if let relay = reason as? RelayConnectionError, relay.isQuotaExhausted {
            return String(localized: "Relay Mode is paused for today, so Purrdr is connecting with \(title) instead.")
        }
        return String(localized: "Couldn’t connect through Relay Mode, so Purrdr is connecting with \(title) instead.")
    }

    private static func displayName(of method: HostConfiguration.ConnectionMethod) -> String {
        switch method {
        case .tailscaleSSH: "Tailscale SSH"
        case .openSSH: "SSH"
        case .https: "HTTPS"
        case .relay: String(localized: "Relay Mode")
        }
    }
}
