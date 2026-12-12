import Foundation
import PurrdrCore
import Testing

/// 中繼模式連線方式的資料面(#979):會員開通才看得到、主機設定存取相容、不同步、不匯出。
@Suite("中繼模式:可見性與主機設定")
struct RelayModeConnectionTests {
    static let keyHash = String(repeating: "ab", count: 32)
    static let hostKey = String(repeating: "cd", count: 32)

    static func address() throws -> RelayAddress {
        try #require(RelayAddress(keyHash: keyHash, hostPublicKey: hostKey))
    }

    static func member(relayMode: Bool) -> Member {
        Member(id: "m1", identities: [], relayMode: relayMode)
    }

    // MARK: - 可見性

    @Test("開通的會員看得到中繼模式,並列在最後;未開通、未登入都看不到")
    func visibilityFollowsMemberRelayMode() {
        #expect(RelayModeAvailability.selectableMethods(for: Self.member(relayMode: true)) == [.tailscaleSSH, .openSSH, .https, .relay])
        #expect(RelayModeAvailability.selectableMethods(for: Self.member(relayMode: false)) == [.tailscaleSSH, .openSSH, .https])
        #expect(RelayModeAvailability.selectableMethods(for: nil) == [.tailscaleSSH, .openSSH, .https])
        #expect(RelayModeAvailability.isAvailable(for: nil) == false)
    }

    typealias FakeBackend = MemberSessionPushDevicesTests.FakeBackend

    private func session(_ backend: FakeBackend) throws -> MemberSession {
        let tokens = InMemoryTokenStore()
        try tokens.setRefreshToken("refresh-1")
        return MemberSession(transport: backend, tokenStore: tokens)
    }

    @Test("後台的 member.relayMode 解出來;舊後台沒有這個欄位視為未開通")
    func memberDecodesRelayMode() async throws {
        for (field, expected) in [(#","relayMode":true"#, true), (#","relayMode":false"#, false), ("", false)] {
            let body = #"{"member":{"id":"m1","identities":[]\#(field)}}"#
            let backend = FakeBackend(["GET /v1/members/me": MemberSessionPushDevicesTests.json(200, body)])
            let member = try #require(try await session(backend).currentMember())
            #expect(member.relayMode == expected)
        }
    }

    // MARK: - 後台 API

    @Test("領憑證:POST relay-tickets 帶 keyHash 與推播裝置 id,回憑證字串")
    func ticketRequest() async throws {
        let backend = FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(
            200, #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z"}"#)])
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))

        let grant = try await session(backend).relayTicket(keyHash: Self.keyHash, deviceID: deviceID)

        #expect(grant.ticket == "t.k.n")
        // 沒有 relayUrl(舊後台、後台尚未開通中繼網址):不猜網址,交給連線端當成「還沒開通」。
        #expect(grant.relayURL == nil)
        let body = try #require(backend.requests.first?.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == ["keyHash": Self.keyHash, "deviceId": deviceID.backendValue])
    }

    @Test("領憑證:回應的 relayUrl 原樣當連線網址(production 與 stage 各自取後台給的值)")
    func ticketCarriesRelayURL() async throws {
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        for url in ["wss://purrdr-relay.example.workers.dev", "wss://relay-stage.example.test"] {
            let body = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z","relayUrl":"\#(url)"}"#
            let backend = FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(200, body)])
            let grant = try await session(backend).relayTicket(keyHash: Self.keyHash, deviceID: deviceID)
            #expect(grant.relayURL?.absoluteString == url)
        }
    }

    @Test("領憑證:後台標註需要更新時帶出 updateRequired 與最低版本;沒標註(欄位缺席)就是不需要")
    func ticketCarriesUpdateRequired() async throws {
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let flagged = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z","updateRequired":true,"minRelayVersion":"1.2.0"}"#
        let flaggedGrant = try await session(FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(200, flagged)]))
            .relayTicket(keyHash: Self.keyHash, deviceID: deviceID)
        #expect(flaggedGrant.updateRequired)
        #expect(flaggedGrant.minRelayVersion == "1.2.0")

        let plain = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z"}"#
        let plainGrant = try await session(FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(200, plain)]))
            .relayTicket(keyHash: Self.keyHash, deviceID: deviceID)
        #expect(plainGrant.updateRequired == false)
        #expect(plainGrant.minRelayVersion == nil)
    }

    @Test("領憑證:relayUrl 不合規格(不是 wss、帶路徑、query、fragment、帳密、空字串、null、不是字串)一律當作沒有")
    func invalidRelayURLIsTreatedAsMissing() async throws {
        let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
        let invalid = [
            #""relayUrl":"ws://relay.example.test""#, #""relayUrl":"https://relay.example.test""#,
            #""relayUrl":"wss://relay.example.test/v1/ws""#, #""relayUrl":"wss://relay.example.test/""#,
            #""relayUrl":"wss://relay.example.test?x=1""#, #""relayUrl":"wss://relay.example.test#frag""#,
            #""relayUrl":"wss://user:pw@example.com""#, #""relayUrl":"wss://""#, #""relayUrl":"""#,
            #""relayUrl":null"#, #""relayUrl":7"#,
        ]
        for field in invalid {
            let body = #"{"ticket":"t.k.n","expiresAt":"2026-12-07T10:02:00.000Z",\#(field)}"#
            let backend = FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(200, body)])
            let grant = try await session(backend).relayTicket(keyHash: Self.keyHash, deviceID: deviceID)
            #expect(grant.ticket == "t.k.n", "憑證本身照常取得: \(field)")
            #expect(grant.relayURL == nil, "\(field)")
        }
    }

    @Test("領憑證失敗:後台的錯誤碼原樣丟出(額度、裝置數、未開通、配對失效)")
    func ticketErrorsKeepBackendCode() async throws {
        for (status, code) in [(429, "relay_quota_exhausted"), (409, "relay_device_limit"), (403, "relay_not_enabled"), (404, "relay_pairing_invalid")] {
            let body = #"{"error":{"code":"\#(code)","message":"m"}}"#
            let backend = FakeBackend(["POST /v1/members/me/relay-tickets": MemberSessionPushDevicesTests.json(status, body)])
            let deviceID = try #require(PushDeviceID(rawValue: "0123456789abcdef"))
            await #expect(throws: BackendError.backend(status: status, code: code, message: "m")) {
                _ = try await session(backend).relayTicket(keyHash: Self.keyHash, deviceID: deviceID)
            }
        }
    }

    @Test("註冊與撤銷中繼配對只送雜湊")
    func registerAndRevokePairing() async throws {
        let backend = FakeBackend(["POST /v1/members/me/relay-pairings": MemberSessionPushDevicesTests.json(201, #"{"registered":true}"#)])
        let session = try session(backend)

        try await session.registerRelayPairing(keyHash: Self.keyHash, name: "Studio")
        try await session.revokeRelayPairing(keyHash: Self.keyHash)

        let requests = backend.requests
        #expect(requests.map(\.method) == ["POST", "DELETE"])
        #expect(requests.map(\.path) == ["/v1/members/me/relay-pairings", "/v1/members/me/relay-pairings/\(Self.keyHash)"])
        let first = try #require(requests.first?.body)
        let json = try #require(try JSONSerialization.jsonObject(with: first) as? [String: String])
        #expect(json == ["keyHash": Self.keyHash, "name": "Studio"])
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
        #expect(!text.contains("ticket"))
        #expect(!text.contains("token"))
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
