#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 不再用的 SSH 裝置權杖(#887):經臨時連線找出它自己的 device_id,由留下的主機撤銷;失敗不擋合併。
@MainActor
@Suite("撤銷另一組連線的 SSH 裝置權杖(#887;合併不再撤銷,供刪除連線方式使用)")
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
}
#endif
