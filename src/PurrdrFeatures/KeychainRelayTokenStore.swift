import Foundation
import PurrdrCore
import Security
import PurrdrNotificationContent

/// 把 Cloudflare API 權杖存在 Keychain(#1311、#1329):每個 Cloudflare 帳號一個項目(與會員無關),只在這支裝置、第一次解鎖後可讀,
/// 不設 `kSecAttrSynchronizable`(不進 iCloud 鑰匙圈),也不送後台。寫入先更新、沒有才新增(同 `KeychainTokenStore`)。
public struct KeychainRelayTokenStore: RelayTokenStore {
    private let keychain: any KeychainAPI
    private let service: String

    static let accountPrefix = "relay.cloudflareToken."

    public init(keychain: any KeychainAPI = SystemKeychain(), service: String = AppIdentity.current.keychainService()) {
        self.keychain = keychain
        self.service = service
    }

    public func token(accountID: String) throws -> String? {
        var query = baseQuery(accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = keychain.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    public func setToken(_ token: String?, accountID: String) throws {
        let query = baseQuery(accountID)
        guard let token else {
            let status = keychain.delete(query)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let data = Data(token.utf8)
        let updateStatus = keychain.update(query, [kSecValueData as String: data])
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError(status: updateStatus) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = keychain.add(item)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    }

    private func baseQuery(_ accountID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.accountPrefix + accountID,
        ]
    }
}
