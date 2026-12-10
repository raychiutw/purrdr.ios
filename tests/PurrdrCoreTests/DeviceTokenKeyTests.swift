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
        let second = config.connections[1].id
        try store.setDeviceToken("first", for: config)
        config = config.selectingConnection(second)
        #expect(try store.deviceToken(for: config) == nil)
        try store.setDeviceToken("second", for: config)
        #expect(try store.deviceToken(for: config.id, connection: config.connections[0].id) == "first")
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

    // MARK: 搬移

    private let target = ConnectionID(UUID())

    @Test("搬移:先寫到新鍵、確認後才刪舊鍵")
    func moveWritesThenDeletes() throws {
        let store = InMemoryDeviceTokenStore()
        let other = UUID()
        try store.setDeviceToken("t", for: other, connection: .legacy(for: other))
        try store.moveDeviceToken(from: (other, .legacy(for: other)), to: (host, target))
        #expect(try store.deviceToken(for: host, connection: target) == "t")
        #expect(try store.deviceToken(for: other, connection: .legacy(for: other)) == nil)
    }

    @Test("搬移:寫入新鍵失敗就不刪舊鍵,資料不丟,可重試")
    func moveFailureKeepsSource() throws {
        let store = FlakyTokenStore()
        let other = UUID()
        try store.inner.setDeviceToken("t", for: other, connection: .legacy(for: other))
        store.failSet = true
        #expect(throws: FlakyTokenStore.Failure.self) {
            try store.moveDeviceToken(from: (other, .legacy(for: other)), to: (host, target))
        }
        #expect(try store.inner.deviceToken(for: other, connection: .legacy(for: other)) == "t")
        store.failSet = false
        try store.moveDeviceToken(from: (other, .legacy(for: other)), to: (host, target))
        #expect(try store.inner.deviceToken(for: host, connection: target) == "t")
    }

    @Test("搬移:新鍵寫入後讀不回同樣的值也不刪舊鍵")
    func moveVerifiesBeforeDelete() throws {
        let store = FlakyTokenStore()
        let other = UUID()
        try store.inner.setDeviceToken("t", for: other, connection: .legacy(for: other))
        store.dropsWrites = true
        #expect(throws: DeviceTokenMoveError.self) {
            try store.moveDeviceToken(from: (other, .legacy(for: other)), to: (host, target))
        }
        #expect(try store.inner.deviceToken(for: other, connection: .legacy(for: other)) == "t")
    }

    @Test("搬移:刪舊鍵失敗時兩邊都還在(寧可重複也不丟);沒有來源權杖則什麼都不做")
    func moveDeleteFailureOrMissingSource() throws {
        let store = FlakyTokenStore()
        let other = UUID()
        try store.inner.setDeviceToken("t", for: other, connection: .legacy(for: other))
        store.failDelete = true
        #expect(throws: FlakyTokenStore.Failure.self) {
            try store.moveDeviceToken(from: (other, .legacy(for: other)), to: (host, target))
        }
        #expect(try store.inner.deviceToken(for: host, connection: target) == "t")
        #expect(try store.inner.deviceToken(for: other, connection: .legacy(for: other)) == "t")

        let empty = InMemoryDeviceTokenStore()
        try empty.moveDeviceToken(from: (other, .legacy(for: other)), to: (host, target))
        #expect(try empty.deviceToken(for: host, connection: target) == nil)
    }

    @Test("搬移:目的地已經有權杖就不蓋掉、也不刪來源")
    func moveNeverOverwrites() throws {
        let store = InMemoryDeviceTokenStore()
        let other = UUID()
        try store.setDeviceToken("src", for: other, connection: .legacy(for: other))
        try store.setDeviceToken("dst", for: host, connection: target)
        try store.moveDeviceToken(from: (other, .legacy(for: other)), to: (host, target))
        #expect(try store.deviceToken(for: host, connection: target) == "dst")
        #expect(try store.deviceToken(for: other, connection: .legacy(for: other)) == "src")
    }
}

/// 可注入失敗的權杖庫(包住記憶體實作)。
final class FlakyTokenStore: DeviceTokenStore, @unchecked Sendable {
    struct Failure: Error {}
    let inner = InMemoryDeviceTokenStore()
    var failSet = false
    var failDelete = false
    var dropsWrites = false

    func deviceToken(for host: UUID, connection: ConnectionID) throws -> String? {
        try inner.deviceToken(for: host, connection: connection)
    }

    func setDeviceToken(_ token: String?, for host: UUID, connection: ConnectionID) throws {
        if token == nil, failDelete { throw Failure() }
        if token != nil, failSet { throw Failure() }
        if token != nil, dropsWrites { return }
        try inner.setDeviceToken(token, for: host, connection: connection)
    }
}
