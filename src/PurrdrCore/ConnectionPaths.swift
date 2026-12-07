import Foundation

/// 一台主機有多種連線方式時的撥號規則(purrdr.ios#899、spec #890 C2)。
///
/// 順序是 `[connection] + alternateConnections`(`HostConfiguration.connections`)。
/// 時間一律由注入的時鐘給,這裡沒有任何等待;定期探測由呼叫端的迴圈驅動。
public enum ConnectionPathPolicy {
    /// 連上之後,每隔這麼久檢查一次有沒有更優先的路徑可用。
    public static let checkInterval: TimeInterval = 60
    /// 一條路徑失敗後,這麼久之內不再試它。
    public static let failureCooldown: TimeInterval = 300
    /// 中繼模式沒開通(`relay_not_enabled`):這麼久之內不再試它(營運者不會一分鐘內就開通)。
    public static let relayNotEnabledCooldown: TimeInterval = 3600
}

/// 失敗的原因屬於「這條路不通」還是「換路也沒用」。
public enum ConnectionPathFailure {
    /// 認證失敗與主機身分變更不換路(別的路徑通了也可能是被冒充或被拒,不能掩蓋);取消也不算路徑失敗。
    public static func blocksFallback(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let ssh = error as? SSHConnectionError {
            switch ssh {
            case .hostKeyUnverified, .hostKeyChanged, .authenticationFailed, .authenticationMethodNotAccepted: return true
            default: return false
            }
        }
        if let service = error as? HostServiceError {
            switch service {
            case .hostIdentityInvalid, .hostIdentityChanged, .hostIdentityMissing: return true
            case .notPaired, .deviceTokenInvalid, .deviceTokenRevoked: return true
            default: return false
            }
        }
        return false
    }

    /// 這個失敗之後多久不再試這條路:中繼額度用完要等到下一個 UTC 0:00(#980),沒開通等一小時,其餘用預設冷卻。
    public static func cooldown(for error: (any Error)?, now: Date) -> TimeInterval {
        guard let relay = error as? RelayConnectionError else { return ConnectionPathPolicy.failureCooldown }
        if relay.isQuotaExhausted { return secondsUntilNextUTCMidnight(from: now) }
        if relay == .notEnabled { return ConnectionPathPolicy.relayNotEnabledCooldown }
        return ConnectionPathPolicy.failureCooldown
    }

    static func secondsUntilNextUTCMidnight(from now: Date) -> TimeInterval {
        let day: TimeInterval = 86_400
        let elapsed = now.timeIntervalSince1970.truncatingRemainder(dividingBy: day)
        return day - (elapsed < 0 ? elapsed + day : elapsed)
    }
}

/// 各路徑的失敗冷卻與探測時間(純值,時間由呼叫端傳入)。路徑以連線方式辨識(每種方式最多一條)。
public struct ConnectionPathBook: Sendable, Equatable {
    private var coolingUntil: [HostConfiguration.ConnectionMethod: Date] = [:]
    private var lastCheck: Date?

    public init() {}

    public func isCoolingDown(_ method: HostConfiguration.ConnectionMethod, now: Date) -> Bool {
        guard let until = coolingUntil[method] else { return false }
        return now < until
    }

    /// 記下一條路徑失敗;冷卻多久依失敗原因(`ConnectionPathFailure.cooldown`),沒給原因用預設。
    public mutating func recordFailure(_ method: HostConfiguration.ConnectionMethod, now: Date, error: (any Error)? = nil) {
        coolingUntil[method] = now.addingTimeInterval(ConnectionPathFailure.cooldown(for: error, now: now))
    }

    public mutating func recordSuccess(_ method: HostConfiguration.ConnectionMethod) {
        coolingUntil[method] = nil
    }

    /// 撥號順序:沒在冷卻的依原順序在前,冷卻中的排在後面(全部都在冷卻時仍照原順序試,不會完全不撥)。
    public func dialOrder(of paths: [HostConfiguration.Connection], now: Date) -> [HostConfiguration.Connection] {
        let ready = paths.filter { !isCoolingDown($0.method, now: now) }
        let cooling = paths.filter { isCoolingDown($0.method, now: now) }
        return ready + cooling
    }

    /// 該不該做一次「找更優先路徑」的檢查;要的話記下這次檢查的時間。
    public mutating func claimCheck(now: Date) -> Bool {
        if let last = lastCheck, now.timeIntervalSince(last) < ConnectionPathPolicy.checkInterval { return false }
        lastCheck = now
        return true
    }

    /// 比目前路徑更優先、而且沒在冷卻的路徑(依優先順序)。
    public func betterCandidates(
        paths: [HostConfiguration.Connection], current: HostConfiguration.ConnectionMethod, now: Date
    ) -> [HostConfiguration.Connection] {
        guard let index = paths.firstIndex(where: { $0.method == current }) else { return [] }
        return paths[..<index].filter { !isCoolingDown($0.method, now: now) }
    }
}

/// 一台主機的路徑選擇:撥號、記失敗、連上後探測更優先的路徑。
/// 「試一條路」由呼叫端以 `attempt` 提供(真正撥號或探測),所以測試用假的就好。
public actor ConnectionPathSelector {
    public typealias Attempt = @Sendable (HostConfiguration.Connection) async throws -> Void

    private var book = ConnectionPathBook()
    private let now: @Sendable () -> Date
    public private(set) var active: HostConfiguration.ConnectionMethod?

    public init(now: @escaping @Sendable () -> Date) { self.now = now }

    /// 依順序試,第一條通的就是目前路徑。認證失敗或身分變更直接丟出、不再試下一條;
    /// 全部不通時丟出優先順序最高、實際試過那一條的錯誤。
    public func dial(paths: [HostConfiguration.Connection], attempt: Attempt) async throws -> HostConfiguration.Connection {
        var firstError: (any Error)?
        for path in book.dialOrder(of: paths, now: now()) {
            do {
                try await attempt(path)
                book.recordSuccess(path.method)
                active = path.method
                return path
            } catch {
                if ConnectionPathFailure.blocksFallback(error) { throw error }
                book.recordFailure(path.method, now: now(), error: error)
                if firstError == nil { firstError = error }
            }
        }
        throw firstError ?? CancellationError()
    }

    /// 呼叫端已經在用某條路徑(例如沒經過 `dial`、或使用者重排後):告訴選擇器目前是哪一條。
    public func adopt(_ method: HostConfiguration.ConnectionMethod) {
        active = method
    }

    /// 目前這條路徑在連線中失敗(由連線層回報):進冷卻。
    public func reportFailure(of method: HostConfiguration.ConnectionMethod, error: (any Error)? = nil) {
        book.recordFailure(method, now: now(), error: error)
    }

    /// 連上後定期呼叫:距上次檢查不到 60 秒就什麼都不做;否則探測比目前更優先的路徑,
    /// 通了回傳它(呼叫端再切換,舊連線到那時才放掉);不通的進冷卻。
    public func probeBetterPath(
        paths: [HostConfiguration.Connection], attempt: Attempt
    ) async -> HostConfiguration.Connection? {
        guard let current = active, book.claimCheck(now: now()) else { return nil }
        for path in book.betterCandidates(paths: paths, current: current, now: now()) {
            do {
                try await attempt(path)
                book.recordSuccess(path.method)
                active = path.method
                return path
            } catch {
                if ConnectionPathFailure.blocksFallback(error) { return nil }
                book.recordFailure(path.method, now: now(), error: error)
            }
        }
        return nil
    }
}
