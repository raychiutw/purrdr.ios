import Foundation
@testable import PurrdrCore
import Testing

/// 有序 connections(ADR-0034、#1268):順序即優先序、目前使用、舊欄位繼續寫出給舊版 app。
@Suite("主機的有序連線方式")
struct HostConnectionsModelTests {
    static func ssh(_ host: String = "studio-mac") -> HostConfiguration.Connection {
        .openSSH(.init(endpoint: SSHEndpoint(host: host, username: "ray")), authentication: .password)
    }

    static let https = HostConfiguration.Connection.https(HostServiceAddress("studio.tail1234.ts.net")!)
    static let relay = HostConfiguration.Connection.relay(
        RelayAddress(keyHash: String(repeating: "a", count: 64), hostPublicKey: String(repeating: "b", count: 64))!)

    static func host() -> HostConfiguration { HostConfiguration(name: "Studio", connection: ssh()) }

    @Test("新建的主機只有一組連線方式,識別由主機 id 推出(舊權杖的鍵不變)")
    func singleConnectionUsesLegacyID() throws {
        let host = Self.host()
        #expect(host.connections.count == 1)
        #expect(host.currentConnectionID == ConnectionID.legacy(for: host.id))
        #expect(host.connection == Self.ssh())
        #expect(!host.automaticFailover)
    }

    @Test("加入連線方式:附在最後、不改目前使用;各自有識別")
    func addingKeepsCurrent() throws {
        let host = Self.host().addingConnection(Self.https).addingConnection(Self.relay)
        #expect(host.connections.map(\.connection.method) == [.openSSH, .https, .relay])
        #expect(host.connection.method == .openSSH)
        #expect(Set(host.connections.map(\.id)).count == 3)
    }

    @Test("選為目前使用:connection 換成那一組,其他組設定不丟(#1208)")
    func selectingSwitchesWithoutLosingSettings() throws {
        var host = Self.host().addingConnection(Self.https)
        let second = try host.connections.element(at: 1).id
        host = host.selectingConnection(second)
        #expect(host.connection == Self.https)
        #expect(try host.connections.element(at: 0).connection == Self.ssh())
        host = try host.selectingConnection(host.connections.element(at: 0).id)
        #expect(host.connection == Self.ssh())
    }

    @Test("沒有的識別不改任何東西")
    func selectingUnknownIsNoop() {
        let host = Self.host().addingConnection(Self.https)
        #expect(host.selectingConnection(ConnectionID(UUID())) == host)
    }

    @Test("重新排序:順序即優先序,必須是同一組識別的排列")
    func reordering() throws {
        let host = Self.host().addingConnection(Self.https).addingConnection(Self.relay)
        let ids = host.connections.map(\.id)
        let reordered = try #require(try host.reorderingConnections([ids.element(at: 2), ids.element(at: 0), ids.element(at: 1)]))
        #expect(reordered.connections.map(\.connection.method) == [.relay, .openSSH, .https])
        #expect(reordered.connection.method == .openSSH)  // 目前使用不因排序而變
        #expect(try host.reorderingConnections([ids.element(at: 0), ids.element(at: 1)]) == nil)
        #expect(try host.reorderingConnections([ids.element(at: 0), ids.element(at: 0), ids.element(at: 1)]) == nil)
    }

    @Test("刪除目前使用那組:改為第一組;最後一組不能刪")
    func removing() throws {
        let host = Self.host().addingConnection(Self.https)
        let removed = try #require(host.removingConnection(host.currentConnectionID))
        #expect(removed.connections.map(\.connection.method) == [.https])
        #expect(removed.connection == Self.https)
        #expect(removed.removingConnection(removed.currentConnectionID) == nil)
    }

    @Test("connection 的 setter 只改目前使用那一組(識別不變)")
    func connectionSetterEditsCurrentOnly() throws {
        var host = Self.host().addingConnection(Self.https)
        let id = host.currentConnectionID
        host.connection = Self.ssh("other-host")
        #expect(host.currentConnectionID == id)
        #expect(try host.connections.element(at: 0).connection == Self.ssh("other-host"))
        #expect(try host.connections.element(at: 1).connection == Self.https)
    }

    // MARK: Keychain 格式

    @Test("多組連線方式存檔再讀回:順序、目前使用、自動備援都在")
    func roundTrip() throws {
        var host = Self.host().addingConnection(Self.https).addingConnection(Self.relay)
        host = try host.selectingConnection(host.connections.element(at: 1).id)
        host.automaticFailover = true
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(decoded == host)
    }

    @Test("舊欄位繼續寫出:目前使用就是舊式那組時,舊版 app 讀到它;換到別組的情況見 HostConnectionsPageTests")
    func legacyFieldsDescribeCurrent() throws {
        var host = Self.host().addingConnection(Self.https)
        host = try #require(host.removingConnection(ConnectionID.legacy(for: host.id)))
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        let nested = try #require(object["connection"] as? [String: Any])
        #expect(nested["method"] as? String == "https")
        #expect(object["connectionMethod"] as? String == "https")
        #expect(object["hostService"] != nil)
        #expect(object["endpoint"] != nil)
        #expect(object["herdr"] != nil)
    }

    @Test("舊版 app 的解碼(只認 connection 與攤平欄位)讀得懂新資料")
    func oldAppDecodesNewData() throws {
        struct OldApp: Decodable {
            struct Connection: Decodable { var method: String }
            var id: UUID
            var name: String
            var connection: Connection
            var connectionMethod: String
        }
        let host = Self.host().addingConnection(Self.https).addingConnection(Self.relay)
        let old = try JSONDecoder().decode(OldApp.self, from: JSONEncoder().encode(host))
        #expect(old.id == host.id)
        #expect(old.connection.method == "openSSH")
        #expect(old.connectionMethod == "openSSH")
    }

    @Test("舊格式資料(沒有 connections)遷移成一組,識別穩定、每次讀都一樣")
    func legacyDataMigratesDeterministically() throws {
        let host = Self.host()
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        object["connections"] = nil
        object["currentConnectionID"] = nil
        object["automaticFailover"] = nil
        let data = try JSONSerialization.data(withJSONObject: object)
        let first = try JSONDecoder().decode(HostConfiguration.self, from: data)
        let second = try JSONDecoder().decode(HostConfiguration.self, from: data)
        #expect(first.connections.count == 1)
        #expect(first.currentConnectionID == ConnectionID.legacy(for: host.id))
        #expect(first == second)
        #expect(first == host)
    }

    @Test("只有一組(識別是舊式)時寫出的 JSON 不多新欄位,與舊格式一致")
    func singleLegacyConnectionOmitsNewKeys() throws {
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.host())) as? [String: Any])
        #expect(object["connections"] == nil)
        #expect(object["automaticFailover"] == nil)
    }

    @Test("刪掉第一組後只剩一組(識別不是舊式):仍要寫出 connections,否則識別會變")
    func survivorWithNewIDKeepsItsID() throws {
        let base = Self.host().addingConnection(Self.https)
        let firstID = try base.connections.element(at: 0).id
        let survivor = try #require(base.removingConnection(firstID))
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(survivor))
        #expect(decoded.currentConnectionID == survivor.currentConnectionID)
        #expect(decoded.currentConnectionID != ConnectionID.legacy(for: survivor.id))
    }

    @Test("原本的備用連線欄位(#1208 的先前連線)原樣保留,不自動轉成連線方式")
    func alternateConnectionsStayAsRecord() throws {
        var host = Self.host()
        host.alternateConnections = [Self.https]
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(decoded.alternateConnections == [Self.https])
        #expect(decoded.connections.count == 1)
    }

    // MARK: 同步與分享

    @Test("同步套用:沿用這支裝置的連線順序與備援開關")
    func syncKeepsLocalOrderAndFailover() throws {
        var local = Self.host().addingConnection(Self.https)
        local.automaticFailover = true
        let synced = try #require(SyncedHost(syncing: local, modifiedAt: Date(timeIntervalSince1970: 1)))
        let applied = try #require(synced.applied(to: local))
        #expect(applied.connections == local.connections)
        #expect(applied.automaticFailover)
        #expect(applied.currentConnectionID == local.currentConnectionID)
    }

    @Test("同步只帶目前使用那一組:其他組的位址不出現")
    func wireCarriesCurrentOnly() throws {
        let host = Self.host().addingConnection(Self.https)  // 目前使用是 SSH,HTTPS 是備用
        let synced = try #require(SyncedHost(syncing: host, modifiedAt: Date(timeIntervalSince1970: 1)))
        #expect(synced.connectionMethod == .openSSH)
        #expect(synced.hostService == nil)
    }
}
