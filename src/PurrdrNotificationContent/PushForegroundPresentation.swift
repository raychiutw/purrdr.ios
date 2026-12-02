import Foundation

/// app 在前景收到推播時要不要顯示(不依賴 UserNotifications,讓規則可在任何平台測)。
public enum PushForegroundPresentation: Equatable, Sendable {
    /// 不顯示:「需要你」等只出現在 Agent 列表。
    case hidden
    /// 橫幅、聲音、留在通知中心(`[.banner, .sound, .list]`)。
    case bannerSoundList

    /// 帳號頁「傳送測試通知」的 `event`(與 `PushRoute.testEvent` 相同)。
    public static let testEvent = "test"

    /// 只有 payload 根層 `event == "test"` 的測試通知要顯示;其餘一律不顯示。
    public init(userInfo: [AnyHashable: Any]) {
        self = (userInfo["event"] as? String) == Self.testEvent ? .bannerSoundList : .hidden
    }
}
