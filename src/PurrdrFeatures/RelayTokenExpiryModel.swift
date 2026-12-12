import Foundation
import Observation
import PurrdrCore

/// 帳號頁的權杖到期提醒(#1313、#1329):依 Cloudflare 帳號,30 天內到期或已失效時提示換新權杖。
/// 進前景與進帳號頁時呼叫 `refresh()`;每天最多查一次 Cloudflare,並重排本機通知。與會員登入狀態無關。
@MainActor
@Observable
public final class RelayTokenExpiryModel {
    /// 各帳號 ID 的到期提醒(30 天內才有)。
    public private(set) var reminders: [String: RelayTokenExpiryReminder.Status] = [:]
    /// 權杖已被撤銷或停用的帳號 ID(到期日已過另算在 `reminders`)。
    public private(set) var invalidAccountIDs: Set<String> = []

    private let monitor: RelayTokenExpiryMonitor
    private let now: @MainActor () -> Date
    /// 每次重新整理加一:讀取途中又開始新一輪,舊一輪的結果就丟棄。
    private var generation = 0

    public init(monitor: RelayTokenExpiryMonitor, now: @escaping @MainActor () -> Date = { .now }) {
        self.monitor = monitor
        self.now = now
    }

    public func reminder(for accountID: String) -> RelayTokenExpiryReminder.Status? { reminders[accountID] }

    public func isTokenInvalid(accountID: String) -> Bool { invalidAccountIDs.contains(accountID) }

    /// 需要換新權杖:已失效或已過期。
    public func needsNewToken(accountID: String) -> Bool {
        if isTokenInvalid(accountID: accountID) { return true }
        if case .expired = reminders[accountID] { return true }
        return false
    }

    public func refresh() async {
        generation += 1
        let thisGeneration = generation
        let current = now()
        let outcomes = await monitor.refresh(now: current)
        guard thisGeneration == generation else { return }
        var updatedReminders: [String: RelayTokenExpiryReminder.Status] = [:]
        var updatedInvalid: Set<String> = []
        for (accountID, outcome) in outcomes {
            switch outcome {
            case .checked(let expiresAt):
                if let status = RelayTokenExpiryReminder.status(expiresAt: expiresAt, now: current) { updatedReminders[accountID] = status }
            case .tokenInvalid:
                updatedInvalid.insert(accountID)
            case .unavailable:
                if let previous = reminders[accountID] { updatedReminders[accountID] = previous }
                if invalidAccountIDs.contains(accountID) { updatedInvalid.insert(accountID) }
            }
        }
        reminders = updatedReminders
        invalidAccountIDs = updatedInvalid
    }
}
