import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 每台主機的狀態(配對、唯讀、主機服務版本、更新提示,#669)的特徵測試:鎖住 `HostsModel` 的現況行為,
/// 重構成「主機狀態」前後都要綠。
@MainActor
@Suite("主機狀態(特徵測試,#669)")
struct HostStateCharacterizationTests {
    static let paired = HostConfiguration(name: "A Paired", hostService: HostServiceAddress("a.tail1234.ts.net")!)
    static let unpaired = HostConfiguration(name: "B Unpaired", hostService: HostServiceAddress("b.tail1234.ts.net")!)

    static func model(
        hosts: [HostConfiguration], tokens: [UUID: String], connections: HostServiceConnections,
        dismissals: any HostServiceUpdateStore = InMemoryHostServiceUpdateStore(), latest: String? = nil
    ) -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = hosts
        let model = HostServiceUpdateTests.model(
            latest: latest, store: store, tokens: InMemoryDeviceTokenStore(tokens: tokens), connections: connections, dismissals: dismissals)
        model.load()
        return model
    }

    @Test("還沒配對的 HTTPS 主機:不讀版本、不讀唯讀、沒有狀態連線;有已配對的主機時預設選已配對的")
    func unpairedHostIsNotQueriedNorSelected() async {
        let connection = FakeHostConnection()
        await connection.setHostServiceVersion("0.9.0")
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let model = Self.model(hosts: [Self.unpaired, Self.paired], tokens: [Self.paired.id: "token"], connections: connections)
        #expect(model.selection == .host(Self.paired.id))
        #expect(model.rows.first { $0.id == Self.unpaired.id }?.needsPairing == true)
        #expect(model.rows.first { $0.id == Self.paired.id }?.needsPairing == false)
        #expect(model.hostStatusConnection(for: Self.unpaired.id) == nil)

        await model.checkHostServiceVersions()

        let versions = Dictionary(uniqueKeysWithValues: model.rows.compactMap { row in row.hostServiceVersion.map { (row.title, $0) } })
        #expect(versions == ["A Paired": "0.9.0"])
    }

    @Test("選取中主機還沒配對:總頁要配對,refreshOverviewFacts 不讀版本")
    func unpairedSelectedHostDoesNotConnect() async {
        let connections = HostServiceConnections()
        let connection = FakeHostConnection()
        await connection.setHostServiceVersion("0.9.0")
        connections.connections = [connection]
        let model = Self.model(hosts: [Self.unpaired], tokens: [:], connections: connections)
        #expect(model.overview?.status == .needsPairing)

        await model.refreshOverviewFacts()

        #expect(model.overview?.status == .needsPairing)
        #expect(model.rows.first?.hostServiceVersion == nil)
    }

    @Test("唯讀:讀到唯讀就切成唯讀;之後讀到可寫入會解除(總頁以最近一次讀到的為準)")
    func overviewReadOnlyFollowsLatestReport() async {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await connection.setReadOnlyDevice(true)
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let model = Self.model(hosts: [Self.paired], tokens: [Self.paired.id: "token"], connections: connections)
        await model.agentList.load()
        #expect(model.overview?.status == .online)

        await model.refreshOverviewFacts()
        #expect(model.overview?.status == .readOnly)

        await connection.setReadOnlyDevice(false)
        await model.refreshOverviewFacts()
        #expect(model.overview?.status == .online)
    }

    @Test("總頁讀版本:refreshOverviewFacts 讀到的主機服務版本顯示在主機列")
    func overviewReadsHostServiceVersion() async {
        let connection = FakeHostConnection()
        await connection.setHostServiceVersion("0.13.1")
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let model = Self.model(hosts: [Self.paired], tokens: [Self.paired.id: "token"], connections: connections)
        #expect(model.rows.first?.hostServiceVersion == nil)

        await model.refreshOverviewFacts()

        #expect(model.rows.first?.hostServiceVersion == "0.13.1")
    }

    @Test("刪除主機:清掉它關閉過的更新提示紀錄")
    func deletingHostClearsDismissedUpdate() async throws {
        let dismissals = InMemoryHostServiceUpdateStore()
        let connection = FakeHostConnection(pushPlugins: FakePushPluginHost())
        await connection.setHostServiceVersion("0.9.0")
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let model = Self.model(
            hosts: [Self.paired], tokens: [Self.paired.id: "token"], connections: connections, dismissals: dismissals, latest: "0.10.0")
        await model.checkHostServiceVersions()
        model.dismissHostServiceUpdate(for: Self.paired.id)
        #expect(dismissals.dismissedVersions()[Self.paired.id] == "0.10.0")

        try await model.delete(Self.paired.id)

        #expect(dismissals.dismissedVersions()[Self.paired.id] == nil)
    }

    @Test("存檔重建主機成員後,讀過的主機服務版本與關閉的提示仍在")
    func stateSurvivesSaveRebuildingMember() async {
        let connection = FakeHostConnection(pushPlugins: FakePushPluginHost())
        await connection.setHostServiceVersion("0.9.0")
        let connections = HostServiceConnections()
        connections.connections = [connection]
        let model = Self.model(
            hosts: [Self.paired], tokens: [Self.paired.id: "token"], connections: connections, latest: "0.10.0")
        await model.checkHostServiceVersions()
        model.dismissHostServiceUpdate(for: Self.paired.id)

        model.didSave(Self.paired)

        #expect(model.rows.first?.hostServiceVersion == "0.9.0")
        #expect(model.rows.first?.hostServiceUpdate == nil)
    }
}

@MainActor
@Suite("切換連線方式(#1211):舊線永久關閉、新線主動探測")
struct ConnectionSwitchTests {
    @Test("儲存新的連線設定:舊連線立即關閉,新連線立刻有期限地探測、結果寫入 connectionProbes(不等輪詢)")
    func switchClosesOldAndProbesNew() async throws {
        let old = FakeHostConnection()
        await old.setHostServiceVersion("0.9.0")
        let replacement = FakeHostConnection()
        await replacement.setHostServiceVersion("0.9.0")
        let connections = HostServiceConnections()
        connections.connections = [old, replacement]
        let paired = HostStateCharacterizationTests.paired
        let model = HostStateCharacterizationTests.model(hosts: [paired], tokens: [paired.id: "token"], connections: connections)
        await model.checkHostServiceVersions()
        #expect(await old.disconnectCount == 0)

        var moved = paired
        moved.connection = .https(HostServiceAddress("new.tail1234.ts.net")!)
        model.didSave(moved)

        try await waitUntil { await MainActor.run { model.connectionProbes[paired.id] != nil } }
        #expect(await old.disconnectCount >= 1)
        guard case .connected? = model.connectionProbes[paired.id] else {
            Issue.record("探測應成功: \(String(describing: model.connectionProbes[paired.id]))")
            return
        }
        #expect(connections.addresses.last?.description.contains("new") == true)
    }

    @Test("新連線連不上:探測結果是失敗並附白話原因,不自動換回舊連線")
    func failedProbeReportsReasonWithoutFallback() async throws {
        let old = FakeHostConnection()
        await old.setHostServiceVersion("0.9.0")
        let broken = FakeHostConnection()
        await broken.setHostServiceVersionFailure(HostServiceError.unreachable)
        let connections = HostServiceConnections()
        connections.connections = [old, broken]
        let paired = HostStateCharacterizationTests.paired
        let model = HostStateCharacterizationTests.model(hosts: [paired], tokens: [paired.id: "token"], connections: connections)
        await model.checkHostServiceVersions()

        var moved = paired
        moved.connection = .https(HostServiceAddress("new.tail1234.ts.net")!)
        model.didSave(moved)

        try await waitUntil { await MainActor.run { model.connectionProbes[paired.id] != nil } }
        guard case .failed(let displayed)? = model.connectionProbes[paired.id] else {
            Issue.record("探測應失敗")
            return
        }
        #expect(!displayed.text.isEmpty)
        #expect(model.hosts.first { $0.id == paired.id }?.connection == moved.connection)
    }
}
