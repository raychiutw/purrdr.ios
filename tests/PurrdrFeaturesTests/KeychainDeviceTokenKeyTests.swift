import Foundation
import PurrdrCore
import PurrdrFeatures
import Testing

/// Keychain 的權杖項目(#1268、ADR-0034):舊式識別那一組沿用原本的 account(舊資料不用搬、舊版 app 照讀),其他組各自一個項目。
@Suite("Keychain 裝置權杖的鍵")
struct KeychainDeviceTokenKeyTests {
    let host = UUID()

    @Test("舊式識別(第一組)的 account 仍是主機 id:既有項目與舊版 app 都讀得到")
    func legacyConnectionKeepsAccount() throws {
        let keychain = FakeKeychain()
        // 模擬 0.59 以前存下的權杖:account 就是主機 id。
        keychain.items[host.uuidString] = Data("pre-existing".utf8)
        let store = KeychainDeviceTokenStore(keychain: keychain)
        #expect(try store.deviceToken(for: host, connection: .legacy(for: host)) == "pre-existing")
        try store.setDeviceToken("updated", for: host, connection: .legacy(for: host))
        #expect(keychain.items[host.uuidString] == Data("updated".utf8))
        #expect(keychain.items.count == 1)
    }

    @Test("其他連線方式各一個項目,account 含連線識別;刪一組不影響另一組")
    func otherConnectionsGetOwnItems() throws {
        let keychain = FakeKeychain()
        let store = KeychainDeviceTokenStore(keychain: keychain)
        let second = ConnectionID(UUID())
        try store.setDeviceToken("a", for: host, connection: .legacy(for: host))
        try store.setDeviceToken("b", for: host, connection: second)
        #expect(keychain.items.count == 2)
        #expect(keychain.items["\(host.uuidString):\(second.rawValue.uuidString)"] == Data("b".utf8))
        try store.setDeviceToken(nil, for: host, connection: second)
        #expect(try store.deviceToken(for: host, connection: .legacy(for: host)) == "a")
        #expect(try store.deviceToken(for: host, connection: second) == nil)
    }
}
