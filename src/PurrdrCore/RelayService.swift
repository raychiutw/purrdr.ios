import Foundation
import Synchronization

/// 這支手機上的一個中繼服務(purrdr.ios#1329):以 Cloudflare 帳號 ID 為鍵,不綁會員。權杖本身另存 Keychain,不在這裡。
public struct RelayService: Sendable, Equatable, Codable, Identifiable {
    public var accountID: String
    /// `wss://purrdr-relay.<子網域>.workers.dev`。
    public var relayURL: String
    /// 最近一次部署(或查到)的中繼版本。
    public var version: String
    public var tokenID: String?
    /// 權杖到期日;沒設到期日是 `nil`。
    public var tokenExpiresAt: Date?

    public var id: String { accountID }

    public init(accountID: String, relayURL: String, version: String, tokenID: String? = nil, tokenExpiresAt: Date? = nil) {
        self.accountID = accountID
        self.relayURL = relayURL
        self.version = version
        self.tokenID = tokenID
        self.tokenExpiresAt = tokenExpiresAt
    }

    /// `workers.dev` 子網域(畫面上認這筆中繼服務用;網址不合預期時是 `nil`)。
    public var subdomain: String? {
        guard let host = URL(string: relayURL)?.host else { return nil }
        let parts = host.split(separator: ".")
        return parts.count >= 4 ? String(parts[1]) : nil
    }
}

/// 中繼服務清單的存放處:只在這支裝置,依帳號 ID 區分、保留新增順序。正式實作存 UserDefaults(`PurrdrFeatures`)。
public protocol RelayServiceStore: Sendable {
    func load() -> [RelayService]
    /// 同一個帳號 ID 取代原本那筆(位置不變),沒有就加到最後。
    func upsert(_ service: RelayService)
    func remove(accountID: String)
    /// 只更新既有那筆的權杖 ID 與到期日;清單裡沒有該帳號就不動。
    func updateToken(accountID: String, tokenID: String, expiresAt: Date?)
}

/// 只存在記憶體的清單:測試使用。
public final class InMemoryRelayServiceStore: RelayServiceStore {
    private let services = Mutex<[RelayService]>([])

    public init() {}

    public func load() -> [RelayService] { services.withLock { $0 } }

    public func upsert(_ service: RelayService) {
        services.withLock { $0 = $0.upsertingService(service) }
    }

    public func remove(accountID: String) {
        services.withLock { $0.removeAll { $0.accountID == accountID } }
    }

    public func updateToken(accountID: String, tokenID: String, expiresAt: Date?) {
        services.withLock { $0 = $0.updatingToken(accountID: accountID, tokenID: tokenID, expiresAt: expiresAt) }
    }
}

extension [RelayService] {
    /// 清單的變換規則放這裡,各種存放實作共用。
    public func upsertingService(_ service: RelayService) -> [RelayService] {
        var updated = self
        if let index = updated.firstIndex(where: { $0.accountID == service.accountID }) {
            updated[index] = service
        } else {
            updated.append(service)
        }
        return updated
    }

    public func updatingToken(accountID: String, tokenID: String, expiresAt: Date?) -> [RelayService] {
        var updated = self
        guard let index = updated.firstIndex(where: { $0.accountID == accountID }) else { return self }
        updated[index].tokenID = tokenID
        updated[index].tokenExpiresAt = expiresAt
        return updated
    }
}
