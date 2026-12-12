import Foundation
import PurrdrCore
import Testing

@Suite("app 金鑰存放:依主機分開")
struct RelayAppKeyStoreTests {
    @Test("存、讀、刪除;各主機互不影響")
    func perHost() throws {
        let store = InMemoryRelayAppKeyStore()
        let first = UUID()
        let second = UUID()

        try store.setAppKey("aa", for: first)
        try store.setAppKey("bb", for: second)

        #expect(try store.appKey(for: first) == "aa")
        try store.setAppKey(nil, for: first)
        #expect(try store.appKey(for: first) == nil)
        #expect(try store.appKey(for: second) == "bb")
    }
}
