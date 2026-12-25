import Foundation
import PurrdrCore
import Testing

/// 裝置權杖以「主機 × 連線方式」為鍵(ADR-0034、#1268):各自保存、各自刪除;搬移先寫後刪、失敗不丟資料。
@Suite("裝置權杖的鍵(主機 × 連線方式)")
struct DeviceTokenKeyTests {
    let host = UUID()
    var legacy: ConnectionID { .legacy(for: host) }

    @Test("同一台主機的不同連線方式各存各的權杖")
    func separateTokensPerConnection() throws {
        let store = InMemoryDeviceTokenStore()
        let second = ConnectionID(UUID())
        try store.setDeviceToken("a", for: host, connection: legacy)
        try store.setDeviceToken("b", for: host, connection: second)
        #expect(try store.deviceToken(for: host, connection: legacy) == "a")
        #expect(try store.deviceToken(for: host, connection: second) == "b")
        try store.setDeviceToken(nil, for: host, connection: second)
        #expect(try store.deviceToken(for: host, connection: legacy) == "a")
        #expect(try store.deviceToken(for: host, connection: second) == nil)
    }

    @Test("只以主機 id 存取的舊接點對應到舊式識別那一組(舊資料與舊版 app 的鍵)")
    func hostOnlyAccessorsUseLegacyConnection() throws {
        let store = InMemoryDeviceTokenStore()
        try store.setDeviceToken("old", for: host)
        #expect(try store.deviceToken(for: host, connection: legacy) == "old")
        #expect(try store.deviceToken(for: host, connection: ConnectionID(UUID())) == nil)
    }

    @Test("依主機設定存取:用的是目前使用那一組的鍵,不是別組的")
    func configurationAccessorsUseCurrentConnection() throws {
        let store = InMemoryDeviceTokenStore()
        var config = HostConfiguration(name: "S", hostService: HostServiceAddress("a.ts.net")!)
        config = config.addingConnection(.https(HostServiceAddress("b.ts.net")!))
        let second = try config.connections.element(at: 1).id
        try store.setDeviceToken("first", for: config)
        config = config.selectingConnection(second)
        #expect(try store.deviceToken(for: config) == nil)
        try store.setDeviceToken("second", for: config)
        #expect(try store.deviceToken(for: config.id, connection: config.connections.element(at: 0).id) == "first")
        #expect(try store.deviceToken(for: config.id, connection: second) == "second")
    }

    @Test("刪掉舊式識別那組後:剩下那組用自己的鍵,舊式鍵的權杖不會被誤讀成它的")
    func removingLegacyGroupDoesNotInheritToken() throws {
        let store = InMemoryDeviceTokenStore()
        var config = HostConfiguration(name: "S", hostService: HostServiceAddress("a.ts.net")!)
        config = config.addingConnection(.https(HostServiceAddress("b.ts.net")!))
        try store.setDeviceToken("first", for: config)
        let survivor = try #require(config.removingConnection(config.currentConnectionID))
        #expect(survivor.currentConnectionID != .legacy(for: survivor.id))
        #expect(try store.deviceToken(for: survivor) == nil)
        #expect(try store.deviceToken(for: survivor.id) == "first", "舊式鍵還在,等呼叫端清掉")
    }
}
