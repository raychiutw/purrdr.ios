import Foundation
import PurrdrCore
import PurrdrFeatures
import Testing

/// Keychain 的 app 金鑰項目(purrdr.host#ADR-0032):依主機分開、只在這支裝置、不同步。
@Suite("Keychain 中繼 app 金鑰")
struct KeychainRelayAppKeyStoreTests {
    @Test("每台主機一個項目:存、讀、更新、刪除;刪一台不影響另一台")
    func perHostItems() throws {
        let keychain = FakeKeychain()
        let store = KeychainRelayAppKeyStore(keychain: keychain)
        let first = UUID()
        let second = UUID()

        try store.setAppKey("aa", for: first)
        try store.setAppKey("bb", for: second)
        #expect(keychain.items.count == 2)
        #expect(keychain.items[first.uuidString] == Data("aa".utf8))

        try store.setAppKey("cc", for: first)
        #expect(try store.appKey(for: first) == "cc")
        try store.setAppKey(nil, for: first)
        #expect(try store.appKey(for: first) == nil)
        #expect(try store.appKey(for: second) == "bb")
    }

    @Test("沒存過:讀到 nil;刪除不存在的項目不丟錯")
    func missingItem() throws {
        let store = KeychainRelayAppKeyStore(keychain: FakeKeychain())

        #expect(try store.appKey(for: UUID()) == nil)
        try store.setAppKey(nil, for: UUID())
    }
}
