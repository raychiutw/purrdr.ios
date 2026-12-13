import Foundation
import PurrdrCore
import PurrdrNotificationContent

/// 把 Cloudflare API 權杖存在 Keychain(#1311、#1329):每個 Cloudflare 帳號一個項目(與會員無關),只在這支裝置、不進 iCloud 鑰匙圈,
/// 也不送後台。
public struct KeychainRelayTokenStore: RelayTokenStore {
    private let items: KeychainDeviceItems

    static let accountPrefix = "relay.cloudflareToken."

    public init(keychain: any KeychainAPI = SystemKeychain(), service: String = AppIdentity.current.keychainService()) {
        items = KeychainDeviceItems(keychain: keychain, service: service)
    }

    public func token(accountID: String) throws -> String? { try items.read(account: Self.accountPrefix + accountID) }

    public func setToken(_ token: String?, accountID: String) throws {
        try items.write(token, account: Self.accountPrefix + accountID)
    }
}
