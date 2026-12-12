import Foundation
import Synchronization

/// Cloudflare API 權杖到期提醒的日期規則(#1313、purrdr.server#ADR-0021):到期前 30、7、1 天各提醒一次。
public enum RelayTokenExpiryReminder {
    /// 到期前幾天提醒。
    public static let leadDays = [30, 7, 1]
    /// 提醒排在當天幾點(本地時間)。
    static let fireHour = 10

    /// 一則要排的本機通知;`identifier` 固定,重排同天數的通知會蓋掉舊的。
    public struct Notice: Sendable, Equatable {
        public var daysBefore: Int
        public var fireDate: Date

        public var identifier: String { "relay-token-expiry-\(daysBefore)" }
    }

    /// 帳號頁要顯示的提醒。
    public enum Status: Sendable, Equatable {
        case upcoming(daysLeft: Int, expiresAt: Date)
        case expired(Date)
    }

    /// 還沒過的提醒日;沒有到期日或已過期是空的。
    public static func notices(expiresAt: Date?, now: Date, calendar: Calendar = .current) -> [Notice] {
        guard let expiresAt, expiresAt > now else { return [] }
        return leadDays.compactMap { days in
            guard let leadDate = calendar.date(byAdding: .day, value: -days, to: expiresAt),
                  let fireDate = calendar.date(bySettingHour: fireHour, minute: 0, second: 0, of: leadDate), fireDate > now else { return nil }
            return Notice(daysBefore: days, fireDate: fireDate)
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

/// 上次查權杖的紀錄(以會員區分):每天最多查一次靠它。正式存 UserDefaults(只在這支裝置)。
public protocol RelayTokenCheckLog: Sendable {
    func lastCheck(memberID: String) -> RelayTokenCheck?
    func record(_ check: RelayTokenCheck, memberID: String)
}

/// 只存在記憶體的查詢紀錄:測試使用。
public final class InMemoryRelayTokenCheckLog: RelayTokenCheckLog {
    private let checks = Mutex<[String: RelayTokenCheck]>([:])

    public init() {}

    public func lastCheck(memberID: String) -> RelayTokenCheck? { checks.withLock { $0[memberID] } }

    public func record(_ check: RelayTokenCheck, memberID: String) { checks.withLock { $0[memberID] = check } }
}

/// 每天最多一次以 `GET /user/tokens/verify` 更新權杖到期日、回報後台並排本機通知;沒有權杖的裝置改用後台記的到期日。
public struct RelayTokenExpiryMonitor: Sendable {
    public enum Outcome: Sendable, Equatable {
        /// 有權杖:今天查過(或沿用今天稍早的結果)。`nil` 是沒設到期日。
        case checked(expiresAt: Date?)
        /// 權杖過期、被撤銷或停用:請會員重建權杖。
        case tokenInvalid
        /// 沒有權杖:後台記的到期日(`nil` 是沒綁定或沒設到期日)。
        case fromBackend(expiresAt: Date?)
        /// 連不上 Cloudflare 或後台:什麼都不動,下次再試。
        case unavailable
    }

    /// 兩次查詢至少相隔這麼久。
    static let checkInterval: TimeInterval = 24 * 3600
    private static let verifyURL = URL(string: "https://api.cloudflare.com/client/v4/user/tokens/verify")!

    private let transport: any RelayDeployTransport
    private let backend: any RelayBindingBackend
    private let tokens: any RelayTokenStore
    private let log: any RelayTokenCheckLog
    private let scheduler: any RelayExpiryNotificationScheduling
    private let calendar: Calendar

    public init(
        transport: any RelayDeployTransport, backend: any RelayBindingBackend, tokens: any RelayTokenStore, log: any RelayTokenCheckLog,
        scheduler: any RelayExpiryNotificationScheduling, calendar: Calendar = .current
    ) {
        self.transport = transport
        self.backend = backend
        self.tokens = tokens
        self.log = log
        self.scheduler = scheduler
        self.calendar = calendar
    }

    /// 進前景與進帳號頁時呼叫:該查才查,並重排通知。
    /// - Parameter deviceID: 回報後台時的裝置(推播裝置 id);讀不到時不回報。
    public func refresh(memberID: String, deviceID: String?, now: Date = .now) async -> Outcome {
        if let token = (try? tokens.token(memberID: memberID)) ?? nil, !token.isEmpty {
            return await refreshHolder(memberID: memberID, token: token, deviceID: deviceID, now: now)
        }
        return await refreshFromBackend(now: now)
    }

    /// 登出時清掉排好的提醒。
    public func clear() async {
        await scheduler.replace(with: [])
    }

    private func refreshHolder(memberID: String, token: String, deviceID: String?, now: Date) async -> Outcome {
        let digest = Self.digest(of: token)
        if let last = log.lastCheck(memberID: memberID), last.tokenDigest == digest, now.timeIntervalSince(last.checkedAt) < Self.checkInterval {
            return await apply(last, now: now)
        }
        let verified: Verification
        do {
            verified = try await verify(token: token)
        } catch {
            return .unavailable
        }
        let check = RelayTokenCheck(checkedAt: now, tokenDigest: digest, invalid: verified.invalid, expiresAt: verified.expiresAt)
        log.record(check, memberID: memberID)
        if !verified.invalid, let tokenID = verified.tokenID, let deviceID {
            try? await backend.reportRelayToken(tokenID: tokenID, expiresAt: verified.expiresAt, deviceID: deviceID)
        }
        return await apply(check, now: now)
    }

    private func apply(_ check: RelayTokenCheck, now: Date) async -> Outcome {
        if check.invalid {
            await scheduler.replace(with: [])
            return .tokenInvalid
        }
        await scheduler.replace(with: RelayTokenExpiryReminder.notices(expiresAt: check.expiresAt, now: now, calendar: calendar))
        return .checked(expiresAt: check.expiresAt)
    }

    private func refreshFromBackend(now: Date) async -> Outcome {
        let binding: RelayBinding?
        do {
            binding = try await backend.relayBinding()
        } catch {
            return .unavailable
        }
        let expiresAt = binding?.latestTokenExpiry
        await scheduler.replace(with: RelayTokenExpiryReminder.notices(expiresAt: expiresAt, now: now, calendar: calendar))
        return .fromBackend(expiresAt: expiresAt)
    }

    // MARK: - Cloudflare

    private struct Verification {
        var invalid: Bool
        var tokenID: String? = nil
        var expiresAt: Date? = nil
    }

    private struct VerifyEnvelope: Decodable {
        var result: Result?

        struct Result: Decodable {
            var id: String
            var status: String
            var expiresOn: String?

            private enum CodingKeys: String, CodingKey {
                case id, status
                case expiresOn = "expires_on"
            }
        }
    }

    private struct Unverifiable: Error {}

    /// 401 與 status 不是 `active` 都是權杖失效;其他(連不上、403、5xx、格式不符)丟錯,當作這次查不到。
    private func verify(token: String) async throws -> Verification {
        let response = try await transport.send(RelayDeployRequest(method: "GET", url: Self.verifyURL, headers: ["Authorization": "Bearer \(token)"]))
        if response.status == 401 { return Verification(invalid: true) }
        guard (200..<300).contains(response.status), let result = (try? JSONDecoder().decode(VerifyEnvelope.self, from: response.body))?.result else {
            throw Unverifiable()
        }
        guard result.status == "active" else { return Verification(invalid: true) }
        return Verification(invalid: false, tokenID: result.id, expiresAt: result.expiresOn.flatMap(RelayBindingWire.parse))
    }

    /// 權杖的指紋(FNV-1a 64 位元):只用來辨認「是不是同一把權杖」,不能還原。
    static func digest(of token: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in token.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
