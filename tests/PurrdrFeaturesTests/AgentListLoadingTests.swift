import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 載入中與離線(#221):不整頁轉圈;還沒讀到的主機各自顯示連線中，太久顯示仍在連線與再試一次;沒網路直接顯示離線。
@MainActor
@Suite("聊天列表載入中與離線")
struct AgentListLoadingTests {
    static let snapshot = Fixtures.data("session.snapshot.ndjson")
    /// 沒有任何 pane 的主機。
    static let emptySnapshot = Fixtures.modifiedLine("session.snapshot.ndjson") { line in
        var result = line["result"] as? [String: Any] ?? [:]
        var snapshot = result["snapshot"] as? [String: Any] ?? [:]
        for key in ["agents", "panes", "tabs", "layouts"] { snapshot[key] = [Any]() }
        result["snapshot"] = snapshot
        line["result"] = result
    }
    static let studio = HostSelection.host(UUID(uuidString: "00000000-0000-0000-0000-0000000002A1")!)
    static let lab = HostSelection.host(UUID(uuidString: "00000000-0000-0000-0000-0000000002A2")!)
    /// 可以手動推進的時間(測試只在 main actor 上讀寫)。
    final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        func advance(seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    static func source(_ host: HostSelection, name: String, connection: any HostConnection, clock: Clock) -> MergedAgentListModel.Source {
        let client = HerdrClient(connection: connection)
        let updates = HostUpdates(client: client, sleep: RecordingSleeper { _ in true }.sleep, now: { clock.now })
        return MergedAgentListModel.Source(
            host: host, name: name, icon: .macMini, list: AgentListModel(updates: updates, host: host),
            actions: WorkspaceActionsModel(client: client, preferences: InMemoryChatPreferencesStore()))
    }

    /// 讀得到快照的主機。
    static func healthy() async -> InMemoryHostService {
        await InMemoryHostService.serving(recordedSnapshots: [snapshot])
    }

    /// 讀不到(每個請求立刻失敗)的主機。
    static func failing() -> InMemoryHostService { InMemoryHostService.unreachable() }

    /// 一直連不上(快照讀取不回應)的主機。
    static func hanging() async -> InMemoryHostService {
        let service = await healthy()
        service.hold("agents.list")
        return service
    }

    /// 連不上的主機,可看「再試一次」是否丟掉卡住的連線(`disconnectCount`)。
    static func hangingFake() async -> FakeHostConnection {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: snapshot)
        await connection.hold("session.snapshot")
        return connection
    }

    @Test("第一次載入：還在連的主機在狀態列顯示「連線中」,讀到的主機的列照常顯示")
    func connectingHostShowsConnecting() async throws {
        let clock = Clock()
        let lab = await Self.hanging().connection()
        let model = MergedAgentListModel()
        model.update(sources: [
            Self.source(Self.studio, name: "Studio", connection: await Self.healthy().connection(), clock: clock),
            Self.source(Self.lab, name: "Lab", connection: lab, clock: clock),
        ], selected: Self.studio)

        let loading = Task { await model.load() }
        defer { loading.cancel() }
        try await waitUntil { await MainActor.run { model.list(for: Self.studio)?.phase == .loaded } }

        #expect(model.content == .list)
        #expect(model.hostStatuses(at: clock.now) == [HostLoadStatus(host: Self.lab, name: "Lab", icon: .macMini, state: .connecting)])
    }

    @Test("連線超過 10 秒：狀態列改成「仍在連線」(可再試一次)")
    func slowHostShowsStillConnecting() async throws {
        let clock = Clock()
        let model = MergedAgentListModel()
        model.update(sources: [Self.source(Self.lab, name: "Lab", connection: await Self.hanging().connection(), clock: clock)], selected: Self.lab)
        let loading = Task { await model.load() }
        defer { loading.cancel() }

        clock.advance(seconds: 9)
        #expect(model.hostStatuses(at: clock.now).map(\.state) == [.connecting])

        clock.advance(seconds: 1)
        #expect(model.hostStatuses(at: clock.now).map(\.state) == [.stillConnecting])
    }

    @Test("多主機：選取中主機讀不到、其他台讀到但沒有列時，錯誤只在那台主機的狀態行，不佔滿畫面")
    func selectedFailureStaysInItsRowWhenOtherHostLoaded() async throws {
        let clock = Clock()
        let studio = await InMemoryHostService.serving(recordedSnapshots: [Self.emptySnapshot]).connection()
        let model = MergedAgentListModel()
        model.update(sources: [
            Self.source(Self.lab, name: "Lab", connection: Self.failing().connection(), clock: clock),
            Self.source(Self.studio, name: "Studio", connection: studio, clock: clock),
        ], selected: Self.lab)

        await model.load()

        #expect(model.content == .list)
        #expect(model.failures.map(\.host) == [Self.lab])
    }

    @Test("所有主機都讀不到、也沒有任何列時，選取中主機的錯誤佔滿畫面")
    func allHostsFailingFillsScreen() async throws {
        let clock = Clock()
        let model = MergedAgentListModel()
        model.update(sources: [
            Self.source(Self.lab, name: "Lab", connection: Self.failing().connection(), clock: clock),
            Self.source(Self.studio, name: "Studio", connection: Self.failing().connection(), clock: clock),
        ], selected: Self.lab)

        await model.load()

        guard case .failed = model.content else {
            Issue.record("沒有佔滿畫面的錯誤：\(model.content)")
            return
        }
    }

    @Test("裝置沒有網路、也沒有任何列：直接顯示離線畫面，不等連線逾時")
    func noNetworkWithoutRowsShowsOffline() async throws {
        let clock = Clock()
        let model = MergedAgentListModel()
        model.update(sources: [Self.source(Self.lab, name: "Lab", connection: await Self.hanging().connection(), clock: clock)], selected: Self.lab)
        let loading = Task { await model.load() }
        defer { loading.cancel() }

        model.isNetworkAvailable = false

        #expect(model.content == .offline)
    }

    @Test("裝置沒有網路但已有列：保留列，不顯示各主機的「連線中」")
    func noNetworkKeepsRowsWithoutConnectingStatuses() async throws {
        let clock = Clock()
        let model = MergedAgentListModel()
        model.update(sources: [
            Self.source(Self.studio, name: "Studio", connection: await Self.healthy().connection(), clock: clock),
            Self.source(Self.lab, name: "Lab", connection: await Self.hanging().connection(), clock: clock),
        ], selected: Self.studio)
        let loading = Task { await model.load() }
        defer { loading.cancel() }
        try await waitUntil { await MainActor.run { model.list(for: Self.studio)?.phase == .loaded } }

        model.isNetworkAvailable = false

        #expect(model.content == .list)
        #expect(model.hostStatuses(at: clock.now).isEmpty)
        #expect(model.sections.flatMap(\.rows).count == 3)
    }

    @Test("讀不到的主機有上次的列時按再試一次：列保留，那台主機改成「連線中」,錯誤行收起")
    func retryKeepsCachedRowsAndShowsConnecting() async throws {
        let clock = Clock()
        let labService = await Self.healthy()
        let model = MergedAgentListModel()
        model.update(sources: [Self.source(Self.lab, name: "Lab", connection: labService.connection(), clock: clock)], selected: Self.lab)
        await model.load()
        labService.fail("agents.list", code: .herdrUnavailable)
        await model.load()
        #expect(model.failures.map(\.host) == [Self.lab])

        clock.advance(seconds: 30)
        model.retry()

        #expect(model.failures.isEmpty)
        #expect(model.hostStatuses(at: clock.now).map(\.state) == [.connecting])
        #expect(model.sections.flatMap(\.rows).count == 3)
        #expect(model.content == .list)
    }

    @Test("仍在連線時按再試一次：丟掉卡住的連線重新開始，狀態回到「連線中」")
    func retryWhileStillConnectingRestartsAttempt() async throws {
        let clock = Clock()
        let lab = await Self.hangingFake()
        let model = MergedAgentListModel()
        model.update(sources: [Self.source(Self.lab, name: "Lab", connection: lab, clock: clock)], selected: Self.lab)
        let loading = Task { await model.load() }
        defer { loading.cancel() }
        try await waitUntil { await lab.heldCount == 1 }
        clock.advance(seconds: 12)
        #expect(model.hostStatuses(at: clock.now).map(\.state) == [.stillConnecting])

        model.retry()

        try await waitUntil { await lab.disconnectCount == 1 }
        #expect(model.hostStatuses(at: clock.now).map(\.state) == [.connecting])
        #expect(model.failures.isEmpty)
    }

    // MARK: - 前景重撥的卡住重建、再試一次(#1211)

    @Test("前景重撥:連線中超過 15 秒就丟掉卡住的連線、重新讀一次(回報重建台數);未滿 15 秒沿用不動")
    func foregroundRebuildsOnlyWhenStuck() async throws {
        let clock = Clock()
        let stuck = await Self.hangingFake()
        let fresh = await Self.hangingFake()
        let model = MergedAgentListModel()
        model.update(sources: [
            Self.source(Self.lab, name: "Lab", connection: stuck, clock: clock),
            Self.source(Self.studio, name: "Studio", connection: fresh, clock: clock),
        ], selected: Self.lab)
        let loading = Task { await model.load() }
        defer { loading.cancel() }
        try await waitUntil { await stuck.heldCount == 1 }
        try await waitUntil { await fresh.heldCount == 1 }

        clock.advance(seconds: 10)
        #expect(model.rebuildStuckConnections(now: clock.now) == 0, "未滿 15 秒不重建")
        #expect(await stuck.disconnectCount == 0)

        clock.advance(seconds: 6)
        #expect(model.rebuildStuckConnections(now: clock.now) == 2, "超過 15 秒的主機都重建")
        try await waitUntil { await stuck.disconnectCount == 1 }
        try await waitUntil { await fresh.disconnectCount == 1 }
        #expect(model.hostStatuses(at: clock.now).map(\.state) == [.connecting, .connecting], "重建後從頭計時")

        clock.advance(seconds: 5)
        #expect(model.rebuildStuckConnections(now: clock.now) == 0, "剛重建的連線不再被拆")
        #expect(await stuck.disconnectCount == 1)
    }

    @Test("讀不到(失敗狀態)按再試一次:先拆掉半死的連線再重建,狀態回到連線中並再讀一次")
    func tryAgainInFailedStateTearsDownThenRebuilds() async throws {
        let clock = Clock()
        let connection = FakeHostConnection()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        let model = MergedAgentListModel()
        model.update(sources: [Self.source(Self.lab, name: "Lab", connection: connection, clock: clock)], selected: Self.lab)
        await model.load()
        #expect(model.failures.map(\.host) == [Self.lab])
        #expect(await connection.disconnectCount == 0)

        await connection.expect(.snapshot, wire: Self.snapshot)
        model.retry()

        try await waitUntil { await connection.disconnectCount == 1 }
        #expect(model.failures.isEmpty)
        #expect(model.hostStatuses(at: clock.now).map(\.state) == [.connecting])
        await model.load()
        #expect(model.sections.flatMap(\.rows).count == 3, "拆掉後重新讀到資料(新的一次連線)")
    }
}
