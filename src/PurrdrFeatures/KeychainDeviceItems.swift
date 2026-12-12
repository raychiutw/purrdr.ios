import Foundation
import Security

/// 只在這支裝置的 Keychain 一般密碼項目(中繼的 app 金鑰與 Cloudflare 權杖共用):第一次解鎖後可讀、不同步 iCloud、用 data protection keychain。
/// 寫入先更新、沒有才新增,失敗時舊值還在;`nil` 是刪除。
struct KeychainDeviceItems {
    let keychain: any KeychainAPI
    let service: String

    func read(account: String) throws -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = keychain.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    func write(_ value: String?, account: String, label: String? = nil) throws {
        let query = baseQuery(account)
        guard let value else {
            let status = keychain.delete(query)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let data = Data(value.utf8)
        let updateStatus = keychain.update(query, [kSecValueData as String: data])
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError(status: updateStatus) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if let label { item[kSecAttrLabel as String] = label }
        let addStatus = keychain.add(item)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}
