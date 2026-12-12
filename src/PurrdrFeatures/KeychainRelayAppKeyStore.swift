import Foundation
import PurrdrCore
import PurrdrNotificationContent

/// 把這台裝置在各主機上的 app 金鑰存在 Keychain(purrdr.host#ADR-0032):每台主機一個項目,只在這支裝置、不進 iCloud 鑰匙圈,
/// 也不送後台。金鑰不進 log。
public struct KeychainRelayAppKeyStore: RelayAppKeyStore {
    private let items: KeychainDeviceItems

    public init(keychain: any KeychainAPI = SystemKeychain(), service: String = AppIdentity.current.keychainService("relay-app-key")) {
        items = KeychainDeviceItems(keychain: keychain, service: service)
    }

    public func appKey(for host: UUID) throws -> String? { try items.read(account: host.uuidString) }

    public func setAppKey(_ key: String?, for host: UUID) throws {
        try items.write(key, account: host.uuidString, label: "Purrdr relay app key")
    }
}
