import Foundation
import Observation
import PurrdrCore

/// 帳號頁的權杖到期提醒(#1313、purrdr.server#ADR-0021):30 天內到期或已失效時提示重建權杖。
/// 進前景與進帳號頁時由 `MemberModel` 呼叫 `refresh(for:)`;每天最多查一次 Cloudflare,並重排本機通知。
@MainActor
@Observable
public final class RelayTokenExpiryModel {
    public private(set) var reminder: RelayTokenExpiryReminder.Status?
    /// 權杖已被撤銷或停用(到期日已過也算 `reminder == .expired`)。
    public private(set) var tokenInvalid = false

    private var memberID: String?
    private let monitor: RelayTokenExpiryMonitor
    private let deviceID: @MainActor () -> String?
    private let now: @Sendable () -> Date

    public init(monitor: RelayTokenExpiryMonitor, deviceID: @escaping @MainActor () -> String?, now: @escaping @Sendable () -> Date = { .now }) {
        self.monitor = monitor
        self.deviceID = deviceID
        self.now = now
    }

    /// 需要重建權杖:已失效或已過期。
    public var needsNewToken: Bool {
        if tokenInvalid { return true }
        if case .expired = reminder { return true }
        return false
    }

    /// 換了會員(含登出)先清掉畫面狀態與排好的通知。
    public func refresh(for member: Member?) async {
        guard let member else {
            memberID = nil
            reminder = nil
            tokenInvalid = false
            await monitor.clear()
            return
        }
        if member.id != memberID {
            memberID = member.id
            reminder = nil
            tokenInvalid = false
        }
        let current = now()
        let outcome = await monitor.refresh(memberID: member.id, deviceID: deviceID(), now: current)
        guard memberID == member.id else { return }
        switch outcome {
        case .checked(let expiresAt), .fromBackend(let expiresAt):
            tokenInvalid = false
            reminder = RelayTokenExpiryReminder.status(expiresAt: expiresAt, now: current)
        case .tokenInvalid:
            tokenInvalid = true
            reminder = nil
        case .unavailable:
            break
        }
    }
}
