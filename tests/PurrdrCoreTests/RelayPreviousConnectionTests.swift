import Foundation
import PurrdrCore
import Testing

/// 改用中繼模式時記下先前的連線設定(#1208 C):只記錄、不備援,不含任何祕密。
@Suite("中繼模式:保留先前的連線設定")
struct RelayPreviousConnectionTests {
    static let relay = HostConfiguration.Connection.relay(
        RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))!)

    static func https() -> HostConfiguration {
        HostConfiguration(name: "Mac", hostService: HostServiceAddress("mac.tail1234.ts.net:8443")!)
    }

    static func tailscale() -> HostConfiguration {
        HostConfiguration(name: "Mac", endpoint: SSHEndpoint(host: "mac", port: 2222, username: "ray"))
    }

    @Test("HTTPS 改用中繼:先前的位址與 Port 記進先前連線,連線方式變成中繼")
    func httpsRecorded() {
        let host = Self.https()
        let switched = host.switchingConnection(to: Self.relay)

        #expect(switched.connectionMethod == .relay)
        #expect(switched.id == host.id)
        #expect(switched.previousConnection(.https) == host.connection)
        #expect(switched.previousConnectionMethods == [.https])
    }

    @Test("Tailscale SSH 與 OpenSSH 改用中繼:使用者名稱、Port、登入方式一併記下")
    func sshRecorded() {
        let tailscale = Self.tailscale().switchingConnection(to: Self.relay)
        #expect(tailscale.previousConnection(.tailscaleSSH)?.ssh?.endpoint == SSHEndpoint(host: "mac", port: 2222, username: "ray"))

        let open = HostConfiguration(
            name: "Mac", endpoint: SSHEndpoint(host: "mac", username: "ray"), openSSH: .importedKey)
        let switched = open.switchingConnection(to: Self.relay)
        #expect(switched.previousConnection(.openSSH)?.authentication == .importedKey)
    }

    @Test("同一種連線再記一次不堆疊:只留最新的一筆")
    func sameMethodDoesNotStack() {
        var host = Self.https().switchingConnection(to: Self.relay)
        let newer = HostConfiguration.Connection.https(HostServiceAddress("other.tail1234.ts.net")!)
        host.connection = newer
        host = host.switchingConnection(to: Self.relay)

        #expect(host.alternateConnections.count == 1)
        #expect(host.previousConnection(.https) == newer)
    }

    @Test("不同種類各留一筆;已經是中繼就不再記(中繼不當備份)")
    func differentMethodsAndRelayNotRecorded() {
        var host = Self.https().switchingConnection(to: Self.relay)
        host.connection = Self.tailscale().connection
        host = host.switchingConnection(to: Self.relay)
        #expect(Set(host.previousConnectionMethods) == [.https, .tailscaleSSH])

        let again = host.switchingConnection(to: Self.relay)
        #expect(again.alternateConnections == host.alternateConnections)
        #expect(!again.previousConnectionMethods.contains(.relay))
    }

    @Test("切回同一種連線:對應的備份清掉,其他種類的保留")
    func switchingBackClearsThatBackup() {
        var host = Self.https().switchingConnection(to: Self.relay)
        host.connection = Self.tailscale().connection
        host = host.switchingConnection(to: Self.relay)

        let back = host.switchingConnection(to: Self.https().connection)

        #expect(back.connectionMethod == .https)
        #expect(back.previousConnection(.https) == nil)
        #expect(back.previousConnection(.tailscaleSSH) != nil)
    }

    @Test("存檔再讀回來:先前連線不變;沒有紀錄的主機是空的")
    func roundTrips() throws {
        let host = Self.https().switchingConnection(to: Self.relay)
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))

        #expect(decoded == host)
        #expect(decoded.previousConnection(.https) == Self.https().connection)
        #expect(Self.https().previousConnectionMethods.isEmpty)
    }

    @Test("主機同步:收到的設定換成非中繼連線時,同種類的備份清掉")
    func syncedConnectionClearsSameMethodBackup() {
        var host = Self.https().switchingConnection(to: Self.relay)
        host = host.switchingConnection(to: Self.https().connection)
        #expect(host.alternateConnections.isEmpty)
    }

    @Test("合併:既有的是中繼、併入的是其他連線方式,併入的設定記成先前連線;既有的不是中繼時照舊不記")
    func mergeRecordsAddedConnectionOnRelayHost() {
        var relayHost = Self.https().switchingConnection(to: Self.relay)
        relayHost.alternateConnections = []
        relayHost.hostServiceID = "id1"
        var added = Self.tailscale()
        added.hostServiceID = "id1"

        let merged = HostMerge.merged(relayHost, with: added).host
        #expect(merged.connectionMethod == .relay)
        #expect(merged.previousConnection(.tailscaleSSH) == added.connection)

        var plain = Self.tailscale()
        plain.hostServiceID = "id1"
        var addedHTTPS = Self.https()
        addedHTTPS.hostServiceID = "id1"
        #expect(HostMerge.merged(plain, with: addedHTTPS).host.alternateConnections.isEmpty)
    }
}
