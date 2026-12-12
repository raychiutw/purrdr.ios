import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 中繼服務清單的 UserDefaults 實作(#1329):依帳號 ID 區分、保留新增順序,壞資料當成空清單。
@Suite("中繼服務清單:UserDefaults")
struct UserDefaultsRelayServiceStoreTests {
    private static func makeDefaults() -> UserDefaults {
        let suite = "relay-service-store-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private static func service(_ accountID: String, version: String = "2.0.0") -> RelayService {
        RelayService(accountID: accountID, relayURL: "wss://purrdr-relay.\(accountID).workers.dev", version: version)
    }

    @Test("沒存過:空清單")
    func startsEmpty() {
        #expect(UserDefaultsRelayServiceStore(defaults: Self.makeDefaults()).load().isEmpty)
    }

    @Test("多筆依新增順序存取;同一個帳號 ID 取代原本那筆、位置不變")
    func upsertKeepsOrderAndReplaces() {
        let store = UserDefaultsRelayServiceStore(defaults: Self.makeDefaults())

        store.upsert(Self.service("acct-a"))
        store.upsert(Self.service("acct-b"))
        store.upsert(Self.service("acct-a", version: "2.1.0"))

        #expect(store.load().map(\.accountID) == ["acct-a", "acct-b"])
        #expect(store.load().first?.version == "2.1.0")
    }

    @Test("另一個實例讀得到(真的寫進 UserDefaults)")
    func persistsAcrossInstances() {
        let defaults = Self.makeDefaults()
        UserDefaultsRelayServiceStore(defaults: defaults).upsert(Self.service("acct-a"))

        #expect(UserDefaultsRelayServiceStore(defaults: defaults).load().map(\.accountID) == ["acct-a"])
    }

    @Test("刪除只移除該帳號;刪不存在的帳號不動")
    func removeOnlyThatAccount() {
        let store = UserDefaultsRelayServiceStore(defaults: Self.makeDefaults())
        store.upsert(Self.service("acct-a"))
        store.upsert(Self.service("acct-b"))

        store.remove(accountID: "acct-a")
        store.remove(accountID: "none")

        #expect(store.load().map(\.accountID) == ["acct-b"])
    }

    @Test("只更新既有那筆的權杖 ID 與到期日;清單沒有該帳號就不動")
    func updateTokenOnlyExisting() {
        let store = UserDefaultsRelayServiceStore(defaults: Self.makeDefaults())
        store.upsert(Self.service("acct-a"))
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)

        store.updateToken(accountID: "acct-a", tokenID: "tok-1", expiresAt: expiry)
        store.updateToken(accountID: "none", tokenID: "tok-2", expiresAt: nil)

        let services = store.load()
        #expect(services.count == 1)
        #expect(services.first?.tokenID == "tok-1")
        #expect(services.first?.tokenExpiresAt == expiry)
    }

    @Test("壞資料:當成空清單,不閃退;之後新增會覆蓋壞資料")
    func corruptDataReadsAsEmpty() {
        let defaults = Self.makeDefaults()
        defaults.set(Data("not json".utf8), forKey: UserDefaultsRelayServiceStore.key)
        let store = UserDefaultsRelayServiceStore(defaults: defaults)

        #expect(store.load().isEmpty)
        store.upsert(Self.service("acct-a"))
        #expect(store.load().map(\.accountID) == ["acct-a"])
    }
}
