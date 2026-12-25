import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 設定 tab 的主機狀態要跟著聊天列表同一份每主機更新來源(`HostUpdates`)動,不是只在開啟時測一次。
@MainActor
@Suite("設定的主機狀態即時更新")
struct SettingsHostStatusLiveTests {
    @Test("設定顯示期間,連線中斷會變離線(聊天列表沒在跑也一樣)")
    func settingsStatusFollowsHostUpdates() async throws {
        let wire = Fixtures.data("session.snapshot.ndjson")
        let started = Fixtures.data("events.subscribe.started.ndjson")
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: wire)
        await connection.expectSubscription(wire: started)
        await connection.expect(.snapshot, wire: wire)  // 訂閱後對帳
        let sleeper = RecordingSleeper { _ in true }
        let model = HostOverviewTests.httpsModel(connection: connection, sleep: sleeper.sleep)
        let id = HostOverviewTests.buildBox.id

        // 沒有任何聊天列表的 task 在跑;只有設定頁自己掛上來。
        let task = Task { await model.runHostStatus() }
        defer { task.cancel() }

        try await waitUntil { await MainActor.run { model.overview(for: .host(id))?.status == .online } }

        try await connection.finish(subscription: 0, throwing: HostServiceError.unreachable)
        try await waitUntil {
            await MainActor.run {
                if case .offline? = model.overview(for: .host(id))?.status { return true }
                return false
            }
        }
    }

    @Test("編輯連線方式(didSave 重建 list):runKey 會變,設定的 task 才會改掛新 list")
    func runKeyChangesWhenConnectionEdited() {
        let store = MemoryHostStore()
        store.hosts = [HostOverviewTests.studio]
        let service = FakeHostConnection()
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: BridgesByAddress(["studio-mac": service]).access(),
            makeChannel: ChannelFactory().make)
        model.load()
        let before = model.agentList.runKey

        let edited = HostOverviewTests.studio.editingSSH { $0.endpoint.port = 2200 }
        store.hosts = [edited]
        model.didSave(edited)

        #expect(model.agentList.runKey != before, "list 被換掉但 runKey 沒變:設定會掛在被淘汰的舊 list 上")
    }

    @Test("進出 Demo 模式(已存主機清單不變、來源換掉):runKey 會變")
    func runKeyChangesWhenEnteringDemo() {
        let model = HostOverviewTests.httpsModel()
        let before = model.agentList.runKey
        model.enterDemoMode()
        #expect(model.agentList.runKey != before)
    }
}
