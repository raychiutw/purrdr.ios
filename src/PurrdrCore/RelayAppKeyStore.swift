import Foundation
import Synchronization

/// 這台裝置在某台主機上的 app 金鑰存放(purrdr.host#ADR-0032):依主機分開,正式實作是 Keychain(不同步)。
public protocol RelayAppKeyStore: Sendable {
    func appKey(for host: UUID) throws -> String?
    /// `nil` 表示刪除。
    func setAppKey(_ key: String?, for host: UUID) throws
}

/// 只存在記憶體:測試使用。
public final class InMemoryRelayAppKeyStore: RelayAppKeyStore {
    private let keys = Mutex<[UUID: String]>([:])

    public init() {}

    public func appKey(for host: UUID) throws -> String? { keys.withLock { $0[host] } }

    public func setAppKey(_ key: String?, for host: UUID) throws { keys.withLock { $0[host] = key } }
}
