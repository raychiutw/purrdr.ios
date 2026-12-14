#if os(macOS)
import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 主機連線建立後在背景清除舊版 app 留下的主題參考檔(#1347):已安裝才移除、唯讀裝置不動、失敗不影響連線。
@MainActor
@Suite("主題參考檔:連線建立後背景清除")
struct HostThemeReferenceCleanupWiringTests {
    static let pin = HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww")!
    static let studio = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio", username: "demo"), operatingSystem: .macOS, hostKeyPin: pin)

    private func makeModel(connection: CleaningHostConnection) -> HostsModel {
        let bridges = BridgesByAddress(["studio": connection])
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: bridges.access(), makeChannel: bridges.make)
        model.load()
        return model
    }

    @Test("參考檔已安裝：連線建立後背景送 remove")
    func removesInstalledReferenceInBackground() async throws {
        let connection = CleaningHostConnection(installed: true)
        let model = makeModel(connection: connection)

        _ = model.member(for: .host(Self.studio.id))

        try await waitUntil { connection.removeCount >= 1 }
    }

    @Test("參考檔沒安裝：只查狀態，不送 remove")
    func doesNotWriteWhenNotInstalled() async throws {
        let connection = CleaningHostConnection(installed: false)
        let model = makeModel(connection: connection)

        _ = model.member(for: .host(Self.studio.id))

        try await waitUntil { connection.statusCount >= 1 }
        #expect(connection.removeCount == 0)
    }

    @Test("唯讀裝置：不查也不送")
    func skipsReadOnlyDevice() async throws {
        let connection = CleaningHostConnection(installed: true)
        let model = makeModel(connection: connection)
        model.member(for: .host(Self.studio.id)).state.readOnly.replace(isReadOnly: true)

        for _ in 0..<100 { await Task.yield() }

        #expect(connection.removeCount == 0)
    }

    @Test("清除失敗：連線照常建立")
    func failureDoesNotBreakConnection() async throws {
        let connection = CleaningHostConnection(installed: true, failing: true)
        let model = makeModel(connection: connection)

        _ = model.member(for: .host(Self.studio.id))

        try await waitUntil { connection.statusCount >= 1 }
        #expect(connection.removeCount == 0)
    }
}

/// 主機服務連線的替身:主題參考檔的狀態與移除可以計數、注入失敗(其餘操作一律立刻失敗(unreachable))。
private final class CleaningHostConnection: ForwardingHostConnection, HostThemeReferenceClearing {
    let base: any HostConnection = InMemoryHostService.unreachable().connection()
    private let installed: Bool
    private let failing: Bool
    private let counts = Mutex<(status: Int, remove: Int)>((0, 0))

    init(installed: Bool, failing: Bool = false) {
        self.installed = installed
        self.failing = failing
    }

    var statusCount: Int { counts.withLock { $0.status } }
    var removeCount: Int { counts.withLock { $0.remove } }

    func isInstalled() async throws -> Bool {
        counts.withLock { $0.status += 1 }
        if failing { throw HostServiceError.unexpectedResponse }
        return installed
    }

    func remove() async throws { counts.withLock { $0.remove += 1 } }
}
#endif
