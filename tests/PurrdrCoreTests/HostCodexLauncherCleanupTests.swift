import Foundation
import PurrdrCore
import Synchronization
import Testing

/// 連線時清除舊版 app 裝在主機上的 Codex 啟動器(#1484):已安裝才移除,唯讀或讀不到唯讀不做,失敗靜默。
@MainActor
@Suite("Codex 啟動器:連線時清除")
struct HostCodexLauncherCleanupTests {
    @Test("已安裝:送 remove")
    func removesInstalled() async {
        let host = FakeLauncherHost(installed: true)
        await HostCodexLauncherCleanup.run(host: host, isReadOnly: { false })
        #expect(host.removeCount == 1)
    }

    @Test("沒安裝:只查狀態,不送 remove")
    func leavesMissingAlone() async {
        let host = FakeLauncherHost(installed: false)
        await HostCodexLauncherCleanup.run(host: host, isReadOnly: { false })
        #expect(host.statusCount == 1)
        #expect(host.removeCount == 0)
    }

    @Test("唯讀裝置:什麼都不送")
    func skipsReadOnly() async {
        let host = FakeLauncherHost(installed: true)
        await HostCodexLauncherCleanup.run(host: host, isReadOnly: { true })
        #expect(host.statusCount == 0)
        #expect(host.removeCount == 0)
    }

    @Test("讀不到是否唯讀:不查也不送")
    func skipsWhenReadOnlyUnknown() async {
        let host = FakeLauncherHost(installed: true)
        await HostCodexLauncherCleanup.run(host: host, isReadOnly: { throw HostServiceError.unexpectedResponse })
        #expect(host.statusCount == 0)
        #expect(host.removeCount == 0)
    }

    @Test("查狀態失敗:靜默略過,不送 remove")
    func swallowsStatusFailure() async {
        let host = FakeLauncherHost(installed: true, statusError: HostServiceError.unexpectedResponse)
        await HostCodexLauncherCleanup.run(host: host, isReadOnly: { false })
        #expect(host.removeCount == 0)
    }

    @Test("remove 失敗:靜默略過")
    func swallowsRemoveFailure() async {
        let host = FakeLauncherHost(installed: true, removeError: HostServiceError.unexpectedResponse)
        await HostCodexLauncherCleanup.run(host: host, isReadOnly: { false })
        #expect(host.removeCount == 1)
    }
}

private final class FakeLauncherHost: HostCodexLauncherClearing {
    private let installed: Bool
    private let statusError: (any Error)?
    private let removeError: (any Error)?
    private let counts = Mutex<(status: Int, remove: Int)>((0, 0))

    init(installed: Bool, statusError: (any Error)? = nil, removeError: (any Error)? = nil) {
        self.installed = installed
        self.statusError = statusError
        self.removeError = removeError
    }

    var statusCount: Int { counts.withLock { $0.status } }
    var removeCount: Int { counts.withLock { $0.remove } }

    func isInstalled() async throws -> Bool {
        counts.withLock { $0.status += 1 }
        if let statusError { throw statusError }
        return installed
    }

    func remove() async throws {
        counts.withLock { $0.remove += 1 }
        if let removeError { throw removeError }
    }
}
