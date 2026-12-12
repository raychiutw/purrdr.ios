import Foundation
import Synchronization

/// Cloudflare API 權杖到期提醒的日期規則(#1313、#1329):到期前 30、7、1 天各提醒一次,依 Cloudflare 帳號分開排。
public enum RelayTokenExpiryReminder {
    /// 到期前幾天提醒。
    public static let leadDays = [30, 7, 1]
    /// 提醒排在當天幾點(本地時間)。
    static let fireHour = 10

    /// 通知識別碼的共同開頭;清掉舊提醒時靠它辨認。
    public static let identifierPrefix = "relay-token-expiry-"

    /// 一則要排的本機通知;`identifier` 固定(帶帳號 ID),重排同帳號同天數的通知會蓋掉舊的。
    public struct Notice: Sendable, Equatable {
        public var accountID: String
        public var daysBefore: Int
        public var fireDate: Date

        public var identifier: String { "\(RelayTokenExpiryReminder.identifierPrefix)\(accountID)-\(daysBefore)" }
    }

    /// 帳號頁要顯示的提醒。
    public enum Status: Sendable, Equatable {
        case upcoming(daysLeft: Int, expiresAt: Date)
        case expired(Date)
    }

    /// 還沒過的提醒日;沒有到期日或已過期是空的。
    public static func notices(accountID: String, expiresAt: Date?, now: Date, calendar: Calendar = .current) -> [Notice] {
        guard let expiresAt, expiresAt > now else { return [] }
        return leadDays.compactMap { days in
            guard let leadDate = calendar.date(byAdding: .day, value: -days, to: expiresAt),
                  let fireDate = calendar.date(bySettingHour: fireHour, minute: 0, second: 0, of: leadDate), fireDate > now else { return nil }
            return Notice(accountID: accountID, daysBefore: days, fireDate: fireDate)
        }
    }

    /// 30 天內到期或已過期才有;沒有到期日(不會過期)或還久是 `nil`。
    public static func status(expiresAt: Date?, now: Date, calendar: Calendar = .current) -> Status? {
        guard let expiresAt else { return nil }
        if expiresAt <= now { return .expired(expiresAt) }
        let daysLeft = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expiresAt)).day ?? 0
        return daysLeft <= (leadDays.max() ?? 0) ? .upcoming(daysLeft: daysLeft, expiresAt: expiresAt) : nil
    }
}

/// 本機通知的排程介面:iOS 的實作是 `PurrdrFeatures.SystemRelayExpiryNotifier`,測試換成假的。
/// 一次替換所有帳號的提醒。
public protocol RelayExpiryNotificationScheduling: Sendable {
    /// 以這批取代先前排的到期提醒(空的就是全部清掉)。
    func replace(with notices: [RelayTokenExpiryReminder.Notice]) async
}

/// 上次查權杖的結果;`tokenDigest` 讓換了新權杖就不沿用舊結果。
public struct RelayTokenCheck: Sendable, Equatable {
    public var checkedAt: Date
    public var tokenDigest: String
    public var invalid: Bool
    public var expiresAt: Date?

    public init(checkedAt: Date, tokenDigest: String, invalid: Bool, expiresAt: Date?) {
        self.checkedAt = checkedAt
        self.tokenDigest = tokenDigest
        self.invalid = invalid
        self.expiresAt = expiresAt
    }
}

/// 上次查權杖的紀錄(以 Cloudflare 帳號區分):每天最多查一次靠它。正式存 UserDefaults(只在這支裝置)。
public protocol RelayTokenCheckLog: Sendable {
    func lastCheck(accountID: String) -> RelayTokenCheck?
    func record(_ check: RelayTokenCheck, accountID: String)
}

/// 只存在記憶體的查詢紀錄:測試使用。
public final class InMemoryRelayTokenCheckLog: RelayTokenCheckLog {
    private let checks = Mutex<[String: RelayTokenCheck]>([:])

    public init() {}

    public func lastCheck(accountID: String) -> RelayTokenCheck? { checks.withLock { $0[accountID] } }

    public func record(_ check: RelayTokenCheck, accountID: String) { checks.withLock { $0[accountID] = check } }
}

/// 每天最多一次(每個帳號各自)以 `GET /user/tokens/verify` 更新權杖到期日、記進中繼服務清單並排本機通知。
/// 只處理這支手機存有權杖的中繼服務,不連後台。
public struct RelayTokenExpiryMonitor: Sendable {
    public enum Outcome: Sendable, Equatable {
        /// 今天查過(或沿用今天稍早的結果)。`nil` 是沒設到期日。
        case checked(expiresAt: Date?)
        /// 權杖過期、被撤銷或停用:請使用者換新權杖。
        case tokenInvalid
        /// 連不上 Cloudflare:什麼都不動,下次再試。
        case unavailable
    }

    /// 兩次查詢至少相隔這麼久。
    static let checkInterval: TimeInterval = 24 * 3600

    private let cloudflare: CloudflareClient
    private let services: any RelayServiceStore
    private let tokens: any RelayTokenStore
    private let log: any RelayTokenCheckLog
    private let scheduler: any RelayExpiryNotificationScheduling
    private let calendar: Calendar

    public init(
        transport: any CloudflareTransport, services: any RelayServiceStore, tokens: any RelayTokenStore, log: any RelayTokenCheckLog,
        scheduler: any RelayExpiryNotificationScheduling, calendar: Calendar = .current
    ) {
        self.cloudflare = CloudflareClient(transport: transport)
        self.services = services
        self.tokens = tokens
        self.log = log
        self.scheduler = scheduler
        self.calendar = calendar
    }

    /// 進前景與進帳號頁時呼叫:該查才查,並重排通知。回傳各帳號 ID 的結果(沒有權杖的中繼服務不在內)。
    @discardableResult
    public func refresh(now: Date = .now) async -> [String: Outcome] {
        var outcomes: [String: Outcome] = [:]
        var notices: [RelayTokenExpiryReminder.Notice] = []
        for service in services.load() {
            guard let token = tokens.storedToken(accountID: service.accountID) else { continue }
            let outcome = await check(service: service, token: token, now: now)
            outcomes[service.accountID] = outcome
            switch outcome {
            case .checked(let expiresAt):
                notices += RelayTokenExpiryReminder.notices(accountID: service.accountID, expiresAt: expiresAt, now: now, calendar: calendar)
            case .unavailable:
                notices += RelayTokenExpiryReminder.notices(accountID: service.accountID, expiresAt: service.tokenExpiresAt, now: now, calendar: calendar)
            case .tokenInvalid:
                break
            }
        }
        let everythingUnavailable = !outcomes.isEmpty && outcomes.values.allSatisfy { $0 == .unavailable }
        if !everythingUnavailable { await scheduler.replace(with: notices) }
        return outcomes
    }

    private func check(service: RelayService, token: String, now: Date) async -> Outcome {
        let accountID = service.accountID
        let digest = Self.digest(of: token)
        if let last = log.lastCheck(accountID: accountID), last.tokenDigest == digest, now.timeIntervalSince(last.checkedAt) < Self.checkInterval {
            return last.invalid ? .tokenInvalid : .checked(expiresAt: last.expiresAt)
        }
        let verified: Verification
        do {
            verified = try await verify(token: token)
        } catch {
            return .unavailable
        }
        log.record(RelayTokenCheck(checkedAt: now, tokenDigest: digest, invalid: verified.invalid, expiresAt: verified.expiresAt), accountID: accountID)
        if verified.invalid { return .tokenInvalid }
        if let tokenID = verified.tokenID {
            services.updateToken(accountID: accountID, tokenID: tokenID, expiresAt: verified.expiresAt)
        }
        return .checked(expiresAt: verified.expiresAt)
    }

    // MARK: - Cloudflare

    private struct Verification {
        var invalid: Bool
        var tokenID: String? = nil
        var expiresAt: Date? = nil
    }

    /// 401 與 status 不是 `active` 都是權杖失效;其他(連不上、403、5xx、格式不符)丟錯,當作這次查不到。
    private func verify(token: String) async throws -> Verification {
        do {
            let verified = try await cloudflare.verifyToken(token)
            guard verified.status == .active else { return Verification(invalid: true) }
            return Verification(invalid: false, tokenID: verified.id, expiresAt: verified.expiresAt)
        } catch RelayDeploymentError.tokenRejected {
            return Verification(invalid: true)
        }
    }

    /// 權杖的指紋(FNV-1a 64 位元):只用來辨認「是不是同一把權杖」,不能還原。
    public static func digest(of token: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in token.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
