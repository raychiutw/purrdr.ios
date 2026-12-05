#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 被併入 SSH 主機的裝置權杖(#887):經臨時連線找出它自己的 device_id,由留下的主機撤銷;失敗不擋合併。
@MainActor
@Suite("合併主機的 SSH 裝置權杖撤銷(#887)")
struct HostMergeDeviceTokenRevocationTests {
    final class FakeDevices: PairedDevicesManaging, @unchecked Sendable {
        var list: Result<[PairedDeviceRecord], Error>
        var revoked: [String] = []
        var revokeFailure: Error?
        init(_ list: Result<[PairedDeviceRecord], Error> = .success([])) { self.list = list }
        func pairedDevices() async throws -> [PairedDeviceRecord] { try list.get() }
        func revokePairedDevice(_ id: String) async throws {
            if let revokeFailure { throw revokeFailure }
            revoked.append(id)
        }
        func isReadOnlyDevice() async throws -> Bool { false }
    }

    static func record(_ id: String, current: Bool) -> PairedDeviceRecord {
        PairedDeviceRecord(id: id, name: id, isReadOnly: false, pairedAt: Date(timeIntervalSince1970: 0), isCurrentDevice: current)
    }

    static let sharedHostID = "3f9a1c7e5b2d4a8f9c0e1b2a3d4c5e6f"
    let ssh = HostConfiguration(
        name: "Studio Mac", connection: .openSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")), authentication: .password),
        operatingSystem: .macOS)
    let https = HostConfiguration(name: "studio.tail1234.ts.net", hostService: HostServiceAddress("studio.tail1234.ts.net")!)
    let store = MemoryHostStore()
    let tokens = InMemoryDeviceTokenStore()

    /// 先回報 HTTPS、後回報 SSH:SSH 是被併入的那台。
    func makeModel(sshToken: String?) throws -> HostsModel {
        store.hosts = [ssh, https]
        try tokens.setDeviceToken("kept-token", for: https.id)
        if let sshToken { try tokens.setDeviceToken(sshToken, for: ssh.id) }
        let model = HostsModel(
            store: store, demoChannel: FakeHost(),
            hostService: HostServiceAccess(tokens: tokens, pairing: HostServicePairing(http: FakeHostServiceHTTP())),
            makeChannel: ChannelFactory().make)
        model.load()
        try model.learnHostServiceID(Self.sharedHostID, for: https.id)
        try model.learnHostServiceID(Self.sharedHostID, for: ssh.id)
        return model
    }

    @Test("取標了 current 的那筆交給留下主機撤銷")
    func revokesCurrentRecord() async {
        let retired = FakeDevices(.success([Self.record("other", current: false), Self.record("mine", current: true)]))
        let kept = FakeDevices()
        let outcome = await RetiredDeviceRevocation.run(retired: retired, kept: kept)
        #expect(outcome == .revoked)
        #expect(kept.revoked == ["mine"])
    }

    @Test("連不上、沒有 current、撤銷被拒都回 failed 且不丟錯")
    func failuresAreReported() async {
        struct Boom: Error {}
        let unreachable = await RetiredDeviceRevocation.run(retired: FakeDevices(.failure(Boom())), kept: FakeDevices())
        let noCurrent = await RetiredDeviceRevocation.run(
            retired: FakeDevices(.success([Self.record("x", current: false)])), kept: FakeDevices())
        let rejecting = FakeDevices()
        rejecting.revokeFailure = HostServiceError.deviceUnknown
        let rejected = await RetiredDeviceRevocation.run(
            retired: FakeDevices(.success([Self.record("x", current: true)])), kept: rejecting)
        #expect([unreachable, noCurrent, rejected] == [.failed, .failed, .failed])
    }

    @Test("兩台都有權杖、被併入的是 SSH:交給撤銷;失敗時合併仍完成並標出可能的孤兒裝置")
    func failureMarksPossibleOrphan() async throws {
        let model = try makeModel(sshToken: "retired-token")
        var asked: [String] = []
        model.retiredTokenRevoker = { _, _, token, _ in
            asked.append(token)
            return .failed
        }

        try await model.confirmPendingMerge()
        for _ in 0..<300 where model.possibleOrphanDevices.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        #expect(asked == ["retired-token"])
        #expect(model.possibleOrphanDevices == [https.id])
        #expect(model.hosts.map(\.id) == [https.id])
        model.acknowledgePossibleOrphan(on: https.id)
        #expect(model.possibleOrphanDevices.isEmpty)
    }

    @Test("撤銷成功不標孤兒;被併入的沒有權杖(沒東西可撤)不呼叫")
    func successAndNoTokenLeaveNothing() async throws {
        let model = try makeModel(sshToken: "retired-token")
        var asked = 0
        model.retiredTokenRevoker = { _, _, _, _ in
            asked += 1
            return .revoked
        }
        try await model.confirmPendingMerge()
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked == 1)
        #expect(model.possibleOrphanDevices.isEmpty)

        let model2 = try HostMergeDeviceTokenRevocationTests().makeModel(sshToken: nil)
        model2.retiredTokenRevoker = { _, _, _, _ in
            asked += 1
            return .failed
        }
        try await model2.confirmPendingMerge()
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked == 1)
    }
}
#endif
