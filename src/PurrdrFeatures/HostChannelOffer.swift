import Foundation
import PurrdrCore

/// 主機服務更新頻道的切換規則與確認文字(#883)。
///
/// 只有 beta 版 app(`AppEnvironment.beta`,#882)在 stable 主機上提供「加入 beta」;
/// 切回 stable 任何版本的 app 都能做(beta 主機不該被正式版 app 卡住)。
public enum HostChannelOffer {
    public enum Action: Equatable, Sendable {
        case joinBeta
        case backToStable

        /// 切換後的頻道。
        public var target: HostUpdateChannel {
            switch self {
            case .joinBeta: .beta
            case .backToStable: .stable
            }
        }
    }

    /// 這台主機目前在 `current` 頻道、這個 app 是 `app` 時,可以做的切換;沒有就 `nil`。
    public static func action(current: HostUpdateChannel, app: AppEnvironment) -> Action? {
        switch current {
        case .stable: app == .beta ? .joinBeta : nil
        case .beta: .backToStable
        }
    }

    /// 切換前的確認標題。
    public static func title(for action: Action) -> String {
        switch action {
        case .joinBeta: String(localized: "Join Beta?")
        case .backToStable: String(localized: "Switch Back to Stable?")
        }
    }

    /// 切換前的確認內容(白話,不談原理)。
    public static func message(for action: Action) -> String {
        switch action {
        case .joinBeta:
            String(localized: "This host will get new versions earlier, but they may be less stable.")
        case .backToStable:
            String(localized: "The host won’t go back to an older version right away. It switches when a new stable version comes out.")
        }
    }

    /// 按鈕文字。
    public static func buttonTitle(for action: Action) -> String {
        switch action {
        case .joinBeta: String(localized: "Join Beta")
        case .backToStable: String(localized: "Switch Back to Stable")
        }
    }
}
