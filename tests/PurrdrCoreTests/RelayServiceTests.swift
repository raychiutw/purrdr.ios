import Foundation
import PurrdrCore
import Testing

/// 中繼服務清單與權杖存放(purrdr.ios#1329):以 Cloudflare 帳號 ID 為鍵,與會員無關。
@Suite("中繼服務清單")
struct RelayServiceTests {
    static func service(_ accountID: String, version: String = "1.1.0", tokenID: String? = "tok", expiresAt: Date? = nil) -> RelayService {
        RelayService(accountID: accountID, relayURL: "wss://purrdr-relay.\(accountID).workers.dev", version: version, tokenID: tokenID, tokenExpiresAt: expiresAt)
    }

    @Test("新增多筆,以帳號 ID 區分、保留新增順序")
    func keepsSeveralAccounts() {
        let store = InMemoryRelayServiceStore()
        store.upsert(Self.service("acct-b"))
        store.upsert(Self.service("acct-a"))
        #expect(store.load().map(\.accountID) == ["acct-b", "acct-a"])
    }

    @Test("同一個帳號再存:取代原本那筆,不會多一筆")
    func upsertReplacesSameAccount() {
        let store = InMemoryRelayServiceStore()
        store.upsert(Self.service("acct-a", version: "1.0.0"))
        store.upsert(Self.service("acct-b"))
        store.upsert(Self.service("acct-a", version: "1.1.0"))
        #expect(store.load().map(\.accountID) == ["acct-a", "acct-b"])
        #expect(store.load().first?.version == "1.1.0")
    }

    @Test("移除只動那一筆")
    func removeOnlyThatAccount() {
        let store = InMemoryRelayServiceStore()
        store.upsert(Self.service("acct-a"))
        store.upsert(Self.service("acct-b"))
        store.remove(accountID: "acct-a")
        #expect(store.load().map(\.accountID) == ["acct-b"])
    }

    @Test("更新權杖資訊:只改權杖 ID 與到期日,清單裡沒有的帳號不新增")
    func updateTokenOnlyTouchesExisting() {
        let store = InMemoryRelayServiceStore()
        store.upsert(Self.service("acct-a", tokenID: "old"))
        let expiresAt = Date(timeIntervalSince1970: 1_803_772_800)
        store.updateToken(accountID: "acct-a", tokenID: "new", expiresAt: expiresAt)
        store.updateToken(accountID: "ghost", tokenID: "x", expiresAt: nil)

        #expect(store.load().count == 1)
        #expect(store.load().first?.tokenID == "new")
        #expect(store.load().first?.tokenExpiresAt == expiresAt)
        #expect(store.load().first?.version == "1.1.0")
    }

    @Test("編碼後可原樣讀回(UserDefaults 版用)")
    func codableRoundTrip() throws {
        let original = [Self.service("acct-a", expiresAt: Date(timeIntervalSince1970: 1_803_772_800)), Self.service("acct-b", tokenID: nil)]
        let decoded = try JSONDecoder().decode([RelayService].self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
    }

    @Test("權杖依帳號 ID 分開存,互不影響")
    func tokensAreKeyedByAccount() throws {
        let tokens = InMemoryRelayTokenStore()
        try tokens.setToken("token-a", accountID: "acct-a")
        try tokens.setToken("token-b", accountID: "acct-b")
        #expect(tokens.storedToken(accountID: "acct-a") == "token-a")
        #expect(tokens.storedToken(accountID: "acct-b") == "token-b")

        try tokens.setToken(nil, accountID: "acct-a")
        #expect(tokens.storedToken(accountID: "acct-a") == nil)
        #expect(tokens.storedToken(accountID: "acct-b") == "token-b")
    }

    @Test("空字串的權杖當成沒有")
    func emptyTokenCountsAsMissing() throws {
        let tokens = InMemoryRelayTokenStore()
        try tokens.setToken("", accountID: "acct-a")
        #expect(tokens.storedToken(accountID: "acct-a") == nil)
    }
}
