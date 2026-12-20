#if os(macOS)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 每次主機連線建立後在背景清除舊版 app 裝的 Codex 啟動器(#1484):已安裝才移除、唯讀裝置不動、失敗不影響連線、重新連線再試。
@MainActor
@Suite("Codex 啟動器:連線建立後背景清除")
struct HostCodexLauncherCleanupWiringTests {
    static let pin = HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww")!
    static let studio = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio", username: "demo"), operatingSystem: .macOS, hostKeyPin: pin)

    private func makeMember(connection: LauncherCleaningConnection) -> HostMember {
        let bridges = BridgesByAddress(["studio": connection])
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: bridges.access(),
            leftoverClearers: { _ in [connection] }, makeChannel: bridges.make)
        model.load()
        return model.member(for: .host(Self.studio.id))
    }

    /// 讓主機更新來源讀到一份快照(連線建立),等這次連線觸發的清除跑完。
    private func connect(_ member: HostMember, through connection: LauncherCleaningConnection) async {
        await connection.fake.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await member.list.updates.load()
        await member.connectionCleanups?.value
    }

    @Test("啟動器已安裝：連線建立後送 remove")
    func removesInstalledReferenceAfterConnecting() async {
        let connection = LauncherCleaningConnection(installed: true)
        let member = makeMember(connection: connection)

        await connect(member, through: connection)

        #expect(connection.statusCount == 1)
        #expect(connection.removeCount == 1)
    }

    @Test("還沒連線:不查也不送")
    func doesNothingBeforeConnecting() async {
        let connection = LauncherCleaningConnection(installed: true)
        let member = makeMember(connection: connection)

        #expect(member.connectionCleanups == nil)
        #expect(connection.statusCount == 0)
        #expect(connection.removeCount == 0)
    }

    @Test("啟動器沒安裝：只查狀態，不送 remove")
    func doesNotRemoveWhenNotInstalled() async {
        let connection = LauncherCleaningConnection(installed: false)
        let member = makeMember(connection: connection)

        await connect(member, through: connection)

        #expect(connection.statusCount == 1)
        #expect(connection.removeCount == 0)
    }

    @Test("連線回報唯讀裝置：不查也不送，並記下唯讀")
    func skipsReadOnlyDeviceReportedByConnection() async {
        let connection = LauncherCleaningConnection(installed: true)
        await connection.fake.setReadOnlyDevice(true)
        let member = makeMember(connection: connection)

        await connect(member, through: connection)

        #expect(connection.statusCount == 0)
        #expect(connection.removeCount == 0)
        #expect(member.state.readOnly.isReadOnly)
    }

    @Test("清除失敗：連線仍是已連線")
    func failureKeepsConnectionLoaded() async {
        let connection = LauncherCleaningConnection(installed: true, failing: true)
        let member = makeMember(connection: connection)

        await connect(member, through: connection)

        #expect(connection.statusCount == 1)
        #expect(connection.removeCount == 0)
        #expect(member.list.updates.phase == .loaded)
    }

    @Test("重新連線：再清除一次;已連線期間的快照不重複清除")
    func retriesOnReconnect() async {
        let connection = LauncherCleaningConnection(installed: true)
        let member = makeMember(connection: connection)

        await connect(member, through: connection)
        await connect(member, through: connection)
        #expect(connection.statusCount == 1)

        await connection.fake.stub(.snapshot, failure: HostServiceError.unreachable)
        await member.list.updates.load()
        await connect(member, through: connection)

        #expect(connection.statusCount == 2)
        #expect(connection.removeCount == 2)
    }
}

/// 主機服務連線的替身:快照與唯讀由 `fake` 控制，啟動器的狀態與移除可以計數、注入失敗。
private final class LauncherCleaningConnection: ForwardingHostConnection, HostLeftoverClearing {
    let fake = FakeHostConnection()
    var base: any HostConnection { fake }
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
