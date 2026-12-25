import Foundation
@testable import PurrdrCore
import Testing

/// 連線方式頁用到的資料規則(#1269):舊版相容、取代單組設定、備援到中繼的同意。
@Suite("連線方式頁的資料規則")
struct HostConnectionsPageTests {
    private static let ssh = HostConnectionsModelTests.ssh()
    private static let https = HostConnectionsModelTests.https
    private static let relay = HostConnectionsModelTests.relay

    private static func host() -> HostConfiguration { HostConnectionsModelTests.host() }

    private static func flatMethod(_ host: HostConfiguration) throws -> String {
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        return try #require(object["connectionMethod"] as? String)
    }

    private static func nestedMethod(_ host: HostConfiguration) throws -> String {
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        let nested = try #require(object["connection"] as? [String: Any])
        return try #require(nested["method"] as? String)
    }

    @Test("舊版相容:目前使用不是舊式組時,舊欄位仍描述舊式那組(舊版 app 讀的權杖鍵就是它)")
    func legacyFieldsStayOnLegacyEntryWhenCurrentMoves() throws {
        var host = Self.host().addingConnection(Self.https)
        host = try host.selectingConnection(host.connections.element(at: 1).id)
        #expect(host.connection == Self.https)
        #expect(try Self.flatMethod(host) == "openSSH")
        #expect(try Self.nestedMethod(host) == "openSSH")
        // 新欄位仍是真相:讀回來目前使用還是 HTTPS。
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(decoded.connection == Self.https)
        #expect(decoded.currentConnectionID == host.currentConnectionID)
    }

    @Test("舊式那組被刪掉後,舊欄位描述目前使用那組(舊式權杖鍵已清空,舊版 app 只會看到未配對)")
    func legacyFieldsFollowCurrentAfterLegacyRemoved() throws {
        var host = Self.host().addingConnection(Self.https)
        host = try host.selectingConnection(host.connections.element(at: 1).id)
        host = try #require(host.removingConnection(ConnectionID.legacy(for: host.id)))
        #expect(try Self.flatMethod(host) == "https")
    }

    @Test("取代某一組的設定:識別、順序與其他組都不變")
    func replacingKeepsIdentityAndOthers() throws {
        let host = Self.host().addingConnection(Self.https)
        let second = try host.connections.element(at: 1).id
        let other = HostConfiguration.Connection.https(HostServiceAddress("other.example")!)
        let replaced = host.replacingConnection(second, with: other)
        #expect(replaced.connections.map(\.id) == host.connections.map(\.id))
        #expect(try replaced.connections.element(at: 1).connection == other)
        #expect(try replaced.connections.element(at: 0).connection == Self.ssh)
        #expect(host.replacingConnection(ConnectionID(UUID()), with: other) == host)
    }

    @Test("備援到中繼的同意:預設關、只存這支裝置、同步套用不蓋掉")
    func relayFailoverConsentIsLocal() throws {
        var host = Self.host().addingConnection(Self.relay)
        #expect(!host.allowsRelayFailover)
        let off = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as? [String: Any])
        #expect(off["allowsRelayFailover"] == nil)
        host.allowsRelayFailover = true
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(decoded.allowsRelayFailover)
        let synced = try #require(SyncedHost(syncing: host, modifiedAt: Date(timeIntervalSince1970: 1)))
        #expect(try #require(synced.applied(to: host)).allowsRelayFailover)
    }
}
