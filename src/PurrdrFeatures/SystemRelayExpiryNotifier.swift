import Foundation
import PurrdrCore
import UserNotifications

/// `RelayExpiryNotificationScheduling` 的 iOS 實作(#1313):以本機通知排到期前 30、7、1 天的提醒。
/// 不在這裡要求通知權限(推播開啟流程負責);沒有權限時排進去的通知不會顯示。
public struct SystemRelayExpiryNotifier: RelayExpiryNotificationScheduling {
    public init() {}

    public func replace(with notices: [RelayTokenExpiryReminder.Notice]) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: RelayTokenExpiryReminder.leadDays.map { "relay-token-expiry-\($0)" })
        for notice in notices {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Your Cloudflare token is expiring")
            content.body = Self.body(daysBefore: notice.daysBefore)
            content.sound = .default
            let fireComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: notice.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: fireComponents, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: trigger))
        }
    }

    static func body(daysBefore: Int) -> String {
        daysBefore == 1
            ? String(localized: "It expires tomorrow. Create a new token in Purrdr to keep your relay working.")
            : String(localized: "It expires in \(daysBefore) days. Create a new token in Purrdr to keep your relay working.")
    }
}

/// `RelayTokenCheckLog` 的 UserDefaults 實作(#1313):只在這支裝置,不同步。
public final class UserDefaultsRelayTokenCheckLog: RelayTokenCheckLog, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ memberID: String) -> String { "relayTokenCheck.\(memberID)" }

    public func lastCheck(memberID: String) -> RelayTokenCheck? {
        guard let stored = defaults.dictionary(forKey: key(memberID)),
              let checkedAt = stored["checkedAt"] as? Double, let digest = stored["digest"] as? String, let invalid = stored["invalid"] as? Bool else { return nil }
        return RelayTokenCheck(
            checkedAt: Date(timeIntervalSince1970: checkedAt), tokenDigest: digest, invalid: invalid,
            expiresAt: (stored["expiresAt"] as? Double).map { Date(timeIntervalSince1970: $0) })
    }

    public func record(_ check: RelayTokenCheck, memberID: String) {
        var stored: [String: Any] = ["checkedAt": check.checkedAt.timeIntervalSince1970, "digest": check.tokenDigest, "invalid": check.invalid]
        if let expiresAt = check.expiresAt { stored["expiresAt"] = expiresAt.timeIntervalSince1970 }
        defaults.set(stored, forKey: key(memberID))
    }
}
