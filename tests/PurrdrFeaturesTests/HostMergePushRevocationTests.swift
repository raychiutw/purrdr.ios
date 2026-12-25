#if os(macOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 合併同一台主機時被併入主機的推播配對不留孤兒(#887、B9):
/// 兩台都開通知時留下的主機保留自己的配對(設定不變)，被併入那組在後台撤銷;只有一台有的搬過去;都沒有不動後台。
///
/// Seam:後台是 `HTTPStub`(記錄收到的 DELETE)、主機清單是 `MemoryHostStore`。
@MainActor
@Suite("合併主機的推播配對(#887)")
struct HostMergePushRevocationTests {
    static let sharedHostID = "3f9a1c7e5b2d4a8f9c0e1b2a3d4c5e6f"
    static let keptHash = String(repeating: "a", count: 64)
    static let retiredHash = String(repeating: "b", count: 64)

    let ssh = HostConfiguration(
        name: "Studio Mac", connection: .openSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")), authentication: .password),
        operatingSystem: .macOS)
    let https = HostConfiguration(name: "studio.tail1234.ts.net", hostService: HostServiceAddress("studio.tail1234.ts.net")!)
    let store = MemoryHostStore()
    let pairings = InMemoryPushPairingStore()
    let backend = HTTPStub()
    let tokens = InMemoryTokenStore()

    func makeModel(push: (PushService) -> Void = { _ in }) throws -> HostsModel {
        try tokens.setRefreshToken("refresh-1")
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-2", member: SubscriptionReplies.member)))
        backend.on("DELETE", "/v1/members/me/push-pairings/\(Self.retiredHash)", .empty(204))
        backend.on("DELETE", "/v1/members/me/push-pairings/\(Self.keptHash)", .empty(204))
        store.hosts = [ssh, https]
        let service = PushService(
            session: MemberSession(transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens),
            platform: FakePushPlatform(), store: pairings,
            device: PushDeviceIdentity(id: PushDeviceID(rawValue: "6f1c2a4e-3b7d-4c8e-9a10-2b3c4d5e6f70")!, name: "iPhone", model: .iPhone),
            configuration: PushConfiguration(
                endpoint: URL(string: "https://backend.test/v1/push")!, environment: .production,
                pluginSource: "raychiutw/purrdr.host/host-plugin"),
            isSignedIn: { true })
        push(service)
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), push: service, makeChannel: ChannelFactory().make)
        model.load()
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)
        return model
    }

    func deletes() -> [String] { backend.requests.filter { $0.method == "DELETE" }.map(\.path) }

    func waitForDeletes(_ count: Int) async throws {
        try await pollWhile(interval: .milliseconds(10)) { deletes().count < count }
    }

    @Test("兩台都開過通知:被併入那組在後台撤銷，留下的保留自己的配對與種類")
    func bothPairedRevokesRetiredOnly() async throws {
        pairings.setKeyHash(Self.keptHash, forHost: ssh.id.uuidString)
        pairings.setKinds([.blocked], forKeyHash: Self.keptHash)
        pairings.setKeyHash(Self.retiredHash, forHost: https.id.uuidString)
        let model = try makeModel()

        try await model.confirmPendingMerge()
        try await waitForDeletes(1)

        #expect(deletes() == ["/v1/members/me/push-pairings/\(Self.retiredHash)"], "被併入主機的後台配對沒有撤銷")
        #expect(pairings.keyHash(forHost: ssh.id.uuidString) == Self.keptHash)
        #expect(pairings.kinds(forKeyHash: Self.keptHash) == [.blocked])
        #expect(pairings.keyHash(forHost: https.id.uuidString) == nil)
    }

    @Test("只有被併入的有通知:搬到留下的主機，後台不撤銷")
    func onlyRetiredPairedMovesOver() async throws {
        pairings.setKeyHash(Self.retiredHash, forHost: https.id.uuidString)
        var service: PushService?
        let model = try makeModel { service = $0 }
        let push = try #require(service)

        try await model.confirmPendingMerge()
        // 哨兵:排在合併之後的撤銷送到後台時,合併若送過撤銷也已經在前面了。
        let sentinel = push.finishForgetting(keyHash: "sentinel", installer: nil)
        await sentinel.value

        #expect(deletes() == ["/v1/members/me/push-pairings/sentinel"])
        #expect(pairings.keyHash(forHost: ssh.id.uuidString) == Self.retiredHash)
    }

    @Test("只有留下的有通知:後台不動")
    func onlyKeptPairedLeavesBackendAlone() async throws {
        pairings.setKeyHash(Self.keptHash, forHost: ssh.id.uuidString)
        var service: PushService?
        let model = try makeModel { service = $0 }
        let push = try #require(service)

        try await model.confirmPendingMerge()
        // 哨兵:排在合併之後的撤銷送到後台時,合併若送過撤銷也已經在前面了。
        let sentinel = push.finishForgetting(keyHash: "sentinel", installer: nil)
        await sentinel.value

        #expect(deletes() == ["/v1/members/me/push-pairings/sentinel"])
        #expect(pairings.keyHash(forHost: ssh.id.uuidString) == Self.keptHash)
    }
}
#endif
