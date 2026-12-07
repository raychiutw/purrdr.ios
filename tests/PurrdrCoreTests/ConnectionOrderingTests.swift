import Foundation
@testable import PurrdrCore
import Testing

/// 主機設定的連線方式順序(#899):新增、重排、同步不丟備用方式、舊資料相容。
@Suite("連線方式排序")
struct ConnectionOrderingTests {
    static func host() -> HostConfiguration {
        HostConfiguration(
            name: "Studio", connection: ConnectionPathTests.https,
            alternateConnections: [ConnectionPathTests.ssh])
    }

    @Test("重排:第一個成為主要連線方式,其餘依序變備用")
    func reorderSwapsPrimary() {
        let reordered = Self.host().reordered([.tailscaleSSH, .https])
        #expect(reordered.connectionMethod == .tailscaleSSH)
        #expect(reordered.alternateConnections.map(\.method) == [.https])
        #expect(reordered.connections.count == 2)
    }

    @Test("重排:沒列到的接在後面、不存在的略過、重複只算一次")
    func reorderIsTolerant() {
        let reordered = Self.host().reordered([.openSSH, .tailscaleSSH, .tailscaleSSH])
        #expect(reordered.connections.map(\.method) == [.tailscaleSSH, .https])
    }

    @Test("新增第二種連線方式排在最後;同一種方式不重複加")
    func addingAlternate() {
        let single = HostConfiguration(name: "Studio", connection: ConnectionPathTests.https)
        let added = single.addingAlternate(ConnectionPathTests.ssh)
        #expect(added.connections.map(\.method) == [.https, .tailscaleSSH])
        #expect(added.addingAlternate(ConnectionPathTests.ssh) == added)
        #expect(added.addingAlternate(ConnectionPathTests.https) == added)
    }

    @Test("移除備用連線方式;主要連線方式不動")
    func removingAlternate() {
        #expect(Self.host().removingAlternate(.tailscaleSSH).connections.map(\.method) == [.https])
        #expect(Self.host().removingAlternate(.https).connections.map(\.method) == [.https, .tailscaleSSH])
    }

    @Test("備用連線方式存檔後讀得回來,順序不變")
    func orderSurvivesCoding() throws {
        let host = Self.host().reordered([.tailscaleSSH, .https])
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(decoded.connections.map(\.method) == [.tailscaleSSH, .https])
    }

    @Test("同步套用:別支裝置換了主要連線方式,這支裝置原本的主要方式留在備用、不重複")
    func syncKeepsPreviousPrimaryAsAlternate() throws {
        let local = HostConfiguration(name: "Studio", connection: ConnectionPathTests.https)
        let address = try #require(local.hostService)
        let synced = SyncedHost(
            id: local.id, name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "ray"),
            connectionMethod: .tailscaleSSH, hostKeyPin: nil, modifiedAt: Date())
        let applied = try #require(synced.applied(to: local))
        #expect(applied.connectionMethod == .tailscaleSSH)
        #expect(applied.alternateConnections == [.https(address)])
        // 再套用一次不會重複。
        #expect(synced.applied(to: applied)?.alternateConnections.map(\.method) == [.https])
    }

    @Test("同步套用:備用裡與新主要方式相同的拿掉")
    func syncDeduplicatesAlternate() throws {
        let local = Self.host()
        let synced = SyncedHost(local, modifiedAt: Date())
        let swapped = local.reordered([.tailscaleSSH, .https])
        let applied = try #require(synced.applied(to: swapped))
        #expect(applied.connectionMethod == .https)
        #expect(applied.connections.map(\.method) == [.https, .tailscaleSSH])
    }
}
