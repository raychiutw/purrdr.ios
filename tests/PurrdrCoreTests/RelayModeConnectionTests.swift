import Foundation
import PurrdrCore
import Testing

/// 中繼模式連線方式的資料面(#979):編輯器選項、主機設定存取相容、不同步、不匯出。
@Suite("中繼模式:可見性與主機設定")
struct RelayModeConnectionTests {
    static let keyHash = String(repeating: "ab", count: 32)
    static let hostKey = String(repeating: "cd", count: 32)

    static func address() throws -> RelayAddress {
        try #require(RelayAddress(keyHash: keyHash, hostPublicKey: hostKey))
    }

    // MARK: - 可見性

    @Test("編輯器的選項:允許時中繼模式列在最後")
    func visibilityFollowsAvailability() {
        #expect(RelayModeAvailability.selectableMethods(relayAvailable: true) == [.tailscaleSSH, .openSSH, .https, .relay])
        #expect(RelayModeAvailability.selectableMethods(relayAvailable: false) == [.tailscaleSSH, .openSSH, .https])
    }

    // MARK: - 主機設定

    @Test("中繼主機存進 Keychain 的 JSON 讀得回來;只有雜湊與公鑰,沒有金鑰或憑證")
    func hostConfigurationRoundTrips() throws {
        let host = HostConfiguration(id: UUID(), name: "Studio", connection: .relay(try Self.address()))

        let data = try JSONEncoder().encode(host)
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: data)

        #expect(decoded == host)
        #expect(decoded.connectionMethod == .relay)
        #expect(decoded.relay == (try Self.address()))
        #expect(decoded.supportsLoginShell == false)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("token"))
        #expect(!text.contains("appKey"))
    }

    @Test("格式不對的雜湊或公鑰不接受")
    func invalidAddressIsRejected() {
        #expect(RelayAddress(keyHash: "abc", hostPublicKey: Self.hostKey) == nil)
        #expect(RelayAddress(keyHash: Self.keyHash, hostPublicKey: String(repeating: "CD", count: 32)) == nil)
        #expect(RelayAddress(keyHash: Self.keyHash, hostPublicKey: String(repeating: "zz", count: 32)) == nil)
    }

    @Test("釘住的公鑰轉回 32 bytes")
    func hostPublicKeyBytes() throws {
        let address = try Self.address()
        #expect(address.hostPublicKeyData == Data(repeating: 0xCD, count: 32))
    }

    @Test("舊版存的主機(沒有 relay 欄位)照常讀取,不受影響")
    func existingHostsAreUnaffected() throws {
        let host = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: try JSONEncoder().encode(host))
        #expect(decoded == host)
        #expect(decoded.relay == nil)
    }

    // MARK: - 同步與匯出

    @Test("主機同步不上傳中繼主機(沒有位址、不改後台格式);其他主機照常")
    func relayHostsAreNotSynced() throws {
        let relayHost = HostConfiguration(id: UUID(), name: "Relay", connection: .relay(try Self.address()))
        let httpsHost = HostConfiguration(name: "Https", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
        var journal = HostSyncJournal()

        let changes = journal.pendingChanges(hosts: [relayHost, httpsHost], now: Date(timeIntervalSince1970: 1_000))

        #expect(changes.count == 1)
        guard case .upsert(let synced) = try #require(changes.first) else {
            Issue.record("不是 upsert")
            return
        }
        #expect(synced.id == httpsHost.id)
    }

    @Test("後台同步回來的快照不會刪掉只存在這支裝置的中繼主機")
    func reconcileKeepsRelayHosts() throws {
        let relayHost = HostConfiguration(id: UUID(), name: "Relay", connection: .relay(try Self.address()))
        var journal = HostSyncJournal()

        let outcome = journal.reconcile(hosts: [relayHost], sent: [], snapshot: HostSyncSnapshot(hosts: [], deletedHostIDs: []))

        #expect(outcome.deletions.isEmpty)
    }

    @Test("分享連結不含中繼設定,也不能匯入成主機")
    func shareLinkCarriesNoRelaySecrets() throws {
        let host = HostConfiguration(id: UUID(), name: "Relay", connection: .relay(try Self.address()))

        // 型別上就沒有:中繼主機不產生分享連結,也沒有同步形狀。
        #expect(HostShareLink.url(sharing: host) == nil)
        #expect(SharedHost(sharing: host) == nil)
        #expect(SyncedHost(syncing: host, modifiedAt: Date()) == nil)

        // 別處產生、method 是中繼的連結,收到也不當成可匯入的主機。
        let forged = HostShareLink.url(
            for: SharedHost(name: "Relay", endpoint: SSHEndpoint(host: "x", port: 22, username: "u"), connectionMethod: .relay))
        #expect(!forged.absoluteString.contains(Self.keyHash))
        #expect(!forged.absoluteString.contains(Self.hostKey))
        #expect(throws: HostShareLinkError.malformed) { _ = try HostShareLink.decode(forged) }
    }
}
