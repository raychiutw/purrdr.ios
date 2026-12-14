import Foundation
import PurrdrCore
import Synchronization
import Testing

/// 連線時清除舊版 app 留在主機上的主題參考檔(#1347、#1341):已安裝才移除，失敗不影響連線。
@MainActor
@Suite("主題參考檔:連線時清除")
struct HostThemeReferenceCleanupTests {
    @Test("參考檔已安裝：送 remove")
    func removesInstalledReference() async {
        let host = FakeThemeReferenceHost(installed: true)

        await HostThemeReferenceCleanup.run(host: host, isReadOnly: { false })

        #expect(host.removeCount == 1)
    }

    @Test("參考檔沒安裝：只查狀態，不送 remove")
    func leavesMissingReferenceAlone() async {
        let host = FakeThemeReferenceHost(installed: false)

        await HostThemeReferenceCleanup.run(host: host, isReadOnly: { false })

        #expect(host.statusCount == 1)
        #expect(host.removeCount == 0)
    }

    @Test("唯讀裝置：什麼都不送")
    func skipsReadOnlyDevice() async {
        let host = FakeThemeReferenceHost(installed: true)

        await HostThemeReferenceCleanup.run(host: host, isReadOnly: { true })

        #expect(host.statusCount == 0)
        #expect(host.removeCount == 0)
    }

    @Test("讀不到是否唯讀：不查也不送")
    func skipsWhenReadOnlyUnknown() async {
        let host = FakeThemeReferenceHost(installed: true)

        await HostThemeReferenceCleanup.run(host: host, isReadOnly: { throw HostServiceError.unexpectedResponse })

        #expect(host.statusCount == 0)
        #expect(host.removeCount == 0)
    }

    @Test("查狀態失敗：靜默略過，不送 remove")
    func swallowsStatusFailure() async {
        let host = FakeThemeReferenceHost(installed: true, statusError: HostServiceError.unexpectedResponse)

        await HostThemeReferenceCleanup.run(host: host, isReadOnly: { false })

        #expect(host.removeCount == 0)
    }

    @Test("remove 失敗：靜默略過")
    func swallowsRemoveFailure() async {
        let host = FakeThemeReferenceHost(installed: true, removeError: HostServiceError.unexpectedResponse)

        await HostThemeReferenceCleanup.run(host: host, isReadOnly: { false })

        #expect(host.removeCount == 1)
    }
}

private final class FakeThemeReferenceHost: HostThemeReferenceClearing {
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
