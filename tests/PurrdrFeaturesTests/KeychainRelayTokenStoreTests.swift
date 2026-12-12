import Foundation
import PurrdrCore
import PurrdrFeatures
import Security
import Testing

/// Cloudflare 權杖與 app 金鑰共用同一組 Keychain 屬性:只在這支裝置、不同步 iCloud、用 data protection keychain。
@Suite("Keychain 中繼權杖與屬性")
struct KeychainRelayTokenStoreTests {
    @Test("每個帳號一個項目:存、讀、更新、刪除;刪一個不影響另一個")
    func perAccountItems() throws {
        let keychain = FakeKeychain()
        let store = KeychainRelayTokenStore(keychain: keychain)

        try store.setToken("t1", accountID: "acct-a")
        try store.setToken("t2", accountID: "acct-b")
        try store.setToken("t3", accountID: "acct-a")
        #expect(try store.token(accountID: "acct-a") == "t3")
        try store.setToken(nil, accountID: "acct-a")
        #expect(try store.token(accountID: "acct-a") == nil)
        #expect(try store.token(accountID: "acct-b") == "t2")
    }

    @Test("沒存過:讀到 nil;刪除不存在的項目不丟錯")
    func missingItem() throws {
        let store = KeychainRelayTokenStore(keychain: FakeKeychain())

        #expect(try store.token(accountID: "none") == nil)
        try store.setToken(nil, accountID: "none")
    }

    @Test("權杖與 app 金鑰新增項目的屬性一致:不同步、data protection keychain、第一次解鎖後僅此裝置")
    func tokenAndAppKeyShareAttributes() throws {
        let tokenKeychain = FakeKeychain()
        let appKeyKeychain = FakeKeychain()
        try KeychainRelayTokenStore(keychain: tokenKeychain).setToken("t", accountID: "acct")
        try KeychainRelayAppKeyStore(keychain: appKeyKeychain).setAppKey("k", for: UUID())

        for keychain in [tokenKeychain, appKeyKeychain] {
            let attributes = try #require(keychain.addedAttributes.first)
            #expect(attributes[kSecAttrSynchronizable as String] as? Bool == false)
            #expect(attributes[kSecUseDataProtectionKeychain as String] as? Bool == true)
            #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        }
    }
}
