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
        #expect(connections.addresses.count == 2)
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
        #expect(connections.addresses.count == 2, "失敗後不自動換回舊連線(沒有再建連線)")
    }
}

/// 連線方式互相切換(#1211):各組合都要關掉舊連線(不再重撥)、主動探測新連線,探測失敗也不換回舊的。
@MainActor
@Suite("切換連線方式:各組合")
struct ConnectionSwitchMatrixTests {
    enum Kind: String, CaseIterable, Sendable { case https, ssh, relay }

    /// 依連線方式發連線(依序取用預先備好的),記錄每種各建了幾條。
    @MainActor final class Factory {
        var queued: [Kind: [FakeHostConnection]] = [:]
        private(set) var built: [Kind: Int] = [:]
        func next(_ kind: Kind) -> any HostConnection {
            built[kind, default: 0] += 1
            return queued[kind]?.isEmpty == false ? queued[kind]!.removeFirst() : FakeHostConnection()
        }
        func access(tokens: InMemoryDeviceTokenStore) -> HostServiceAccess {
            HostServiceAccess.ungated(
                tokens: tokens, deviceName: "iPhone",
                makeConnection: { _, _ in self.next(.https) },
                makeBridgeConnection: { _, _ in self.next(.ssh) },
                makeRelayConnection: { _, _ in self.next(.relay) })
        }
    }

    static func connection(_ kind: Kind) -> HostConfiguration.Connection {
        switch kind {
        case .https: HostStateCharacterizationTests.paired.connection
        case .ssh: HostManagementTests.linux.connection
        case .relay: HostEditorRelayTests.relayHost().connection
        }
    }

    static func ready(version: String? = "0.9.0", failing: (any Error)? = nil) async -> FakeHostConnection {
        let connection = FakeHostConnection()
        await connection.setHostServiceVersion(version)
        await connection.setHostServiceVersionFailure(failing)
        return connection
    }

    nonisolated static let pairs: [(Kind, Kind)] = [(.relay, .https), (.https, .relay), (.ssh, .relay), (.https, .ssh)]

    static func makeModel(from: Kind, factory: Factory) -> (HostsModel, HostConfiguration, MemoryHostStore) {
        var host = HostStateCharacterizationTests.paired
        host.connection = connection(from)
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: factory.access(tokens: InMemoryDeviceTokenStore(tokens: [host.id: "token"])),
            hostServiceUpdates: HostServiceUpdates(releases: FixedHostServiceReleases(nil), store: InMemoryHostServiceUpdateStore()),
            makeChannel: ChannelFactory().make)
        model.load()
        return (model, host, store)
    }

    @Test("切換:舊連線被關閉且之後不再有請求(不重撥)、新連線被探測成功", arguments: pairs)
    func switchRetiresOldAndProbesNew(from: Kind, to: Kind) async throws {
        let old = await Self.ready()
        let replacement = await Self.ready()
        let factory = Factory()
        factory.queued[from] = [old]
        factory.queued[to] = [replacement]
        let (model, host, store) = Self.makeModel(from: from, factory: factory)
        let sink = RecordingDiagnosticSink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in }, clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        model.diagnosticEvents = events
        #expect(model.hostStatusConnection(for: host.id) != nil, "先建立舊連線")
        #expect(factory.built[from] == 1)
        #expect(await old.disconnectCount == 0)
        let requestsBefore = await old.requests.count

        var moved = host
        moved.connection = Self.connection(to)
        store.hosts = [moved]
        model.didSave(moved)

        try await waitUntil { await MainActor.run { model.connectionProbes[host.id] != nil } }
        guard case .connected? = model.connectionProbes[host.id] else {
            Issue.record("\(from)→\(to) 探測應成功: \(String(describing: model.connectionProbes[host.id]))")
            return
        }
        #expect(await old.disconnectCount >= 1, "舊連線已關閉")
        #expect(await old.requests.count == requestsBefore, "舊連線之後沒有再被使用")
        #expect(factory.built[from] == 1, "沒有為舊方式再建連線(不重撥)")
        #expect(factory.built[to] == 1, "新方式只建一條並被探測")

        // 事件:帶新連線的傳輸代碼、舊連線存活毫秒;只有固定代碼與數字,沒有主機名稱、位址、權杖或錯誤文字。
        await events.flush()
        let records = sink.entries.compactMap { if case .event(let record) = $0 { record } else { nil } }
        let code = Self.transportCode(to)
        let switched = try #require(records.first { $0.code == "connection_switched" })
        #expect(switched.fields["transport"] == code && switched.fields["to"] == code && switched.fields["from"] == Self.transportCode(from))
        #expect((switched.fields["old_alive_ms"] ?? -1) >= 0)
        #expect(records.contains { $0.code == "probe_started" } && records.contains { $0.code == "probe_ok" })
        for record in records {
            #expect(record.category == "relay")
            for field in [record.code, record.stage, record.reason].compactMap({ $0 }) {
                #expect(field.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil, "非固定代碼: \(field)")
            }
            let text = "\(record)"
            for word in ["a.tail1234", "100.64.0.9", "ops", "token", String(repeating: "ab", count: 32), String(repeating: "cd", count: 32)] {
                #expect(!text.contains(word), "事件含敏感字串: \(word)")
            }
        }
    }

    static func transportCode(_ kind: Kind) -> Int {
        switch kind {
        case .https: 1
        case .ssh: 2
        case .relay: 3
        }
    }

    @Test("切換後新連線連不上:探測失敗附原因、舊連線維持關閉、沒有自動換回舊方式", arguments: pairs)
    func failedProbeDoesNotSwitchBack(from: Kind, to: Kind) async throws {
        let old = await Self.ready()
        let broken = await Self.ready(failing: HostServiceError.unreachable)
        let factory = Factory()
        factory.queued[from] = [old]
        factory.queued[to] = [broken]
        let (model, host, store) = Self.makeModel(from: from, factory: factory)
        _ = model.hostStatusConnection(for: host.id)

        var moved = host
        moved.connection = Self.connection(to)
        store.hosts = [moved]
        model.didSave(moved)

        try await waitUntil { await MainActor.run { model.connectionProbes[host.id] != nil } }
        guard case .failed(let displayed)? = model.connectionProbes[host.id] else {
            Issue.record("\(from)→\(to) 探測應失敗")
            return
        }
        #expect(!displayed.text.isEmpty)
        #expect(await old.disconnectCount >= 1)
        #expect(factory.built[from] == 1, "失敗後不換回舊方式")
        #expect(model.hosts.first { $0.id == host.id }?.connection == moved.connection)
    }
}
