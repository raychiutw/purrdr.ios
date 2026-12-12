import Foundation
import PurrdrCore
import PurrdrNotificationContent
import Security

/// 把這台裝置在各主機上的 app 金鑰存在 Keychain(purrdr.host#ADR-0032):每台主機一個項目,只在這支裝置、第一次解鎖後可讀,
/// 不設 `kSecAttrSynchronizable`(不進 iCloud 鑰匙圈),也不送後台。金鑰不進 log。
public struct KeychainRelayAppKeyStore: RelayAppKeyStore {
    private let keychain: any KeychainAPI
    private let service: String

    public init(keychain: any KeychainAPI = SystemKeychain(), service: String = AppIdentity.current.keychainService("relay-app-key")) {
        self.keychain = keychain
        self.service = service
    }

    public func appKey(for host: UUID) throws -> String? {
        var query = baseQuery(host)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = keychain.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    public func setAppKey(_ key: String?, for host: UUID) throws {
        let query = baseQuery(host)
        guard let key else {
            let status = keychain.delete(query)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let data = Data(key.utf8)
        let updateStatus = keychain.update(query, [kSecValueData as String: data])
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError(status: updateStatus) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrLabel as String] = "Purrdr relay app key"
        let addStatus = keychain.add(item)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    }

    private func baseQuery(_ host: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: host.uuidString,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}
