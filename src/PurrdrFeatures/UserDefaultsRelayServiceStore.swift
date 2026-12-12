import Foundation
import PurrdrCore

/// `RelayServiceStore` 的 UserDefaults 實作(#1329):清單只在這支裝置(非機密:帳號 ID、網址、版本、權杖 ID 與到期日),權杖本身在 Keychain。
public final class UserDefaultsRelayServiceStore: RelayServiceStore, @unchecked Sendable {
    static let key = "relayServices"

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> [RelayService] {
        lock.withLock { read() }
    }

    public func upsert(_ service: RelayService) {
        lock.withLock { write(read().upsertingService(service)) }
    }

    public func remove(accountID: String) {
        lock.withLock { write(read().filter { $0.accountID != accountID }) }
    }

    public func updateToken(accountID: String, tokenID: String, expiresAt: Date?) {
        lock.withLock { write(read().updatingToken(accountID: accountID, tokenID: tokenID, expiresAt: expiresAt)) }
    }

    private func read() -> [RelayService] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([RelayService].self, from: data)) ?? []
    }

    private func write(_ services: [RelayService]) {
        guard let data = try? JSONEncoder().encode(services) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
