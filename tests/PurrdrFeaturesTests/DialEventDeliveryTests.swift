#if os(macOS)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 撥號事件從連線層到備援的「送達」(#1495 審查):經真實的送出端(`makeDialEventSink`,與 `HostAdapterEnvironment.dialEvents` 同一條),
/// 事件依送出順序由唯一的消費者處理;舊連線晚到的事件被丟掉;三種連線的接線真的把事件送出來。
@MainActor
@Suite("撥號事件的送達")
struct DialEventDeliveryTests {
    let base = HostFailoverModelTests()

    func slot(_ host: HostConfiguration, _ index: Int) -> ConnectionSlot {
        ConnectionSlot(host: host.id, connection: host.connections[index].id)
    }

    func drain(_ model: HostsModel, sent: Int) async throws {
        try await waitUntil(waitingFor: "消費者處理完 \(sent) 個事件") { model.processedDialEvents >= sent }
    }

    @Test("事件依送出順序處理:失敗、連上、失敗 → 連上把次數歸零,不換組")
    func eventsAreProcessedInSendOrder() async throws {
        let host = base.host()
        let (model, _) = base.makeModel(host)
        _ = model.failoverStatus(of: host.id)
        let sink = model.makeDialEventSink(for: slot(host, 0))

        sink(.dialFailed(.unreachable))
        sink(.connected)
        sink(.dialFailed(.unreachable))
        try await drain(model, sent: 3)

        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id, "亂序會讓連上晚到、兩次失敗連在一起而誤換組")
    }

    @Test("連上、掉線、卡住:接回中忽略卡住,留在原組")
    func dropKeepsStatusWhenOrdered() async throws {
        let host = base.host()
        let (model, _) = base.makeModel(host)
        _ = model.failoverStatus(of: host.id)
        let sink = model.makeDialEventSink(for: slot(host, 0))

        sink(.connected)
        sink(.dropped)
        sink(.dialStalled)
        try await drain(model, sent: 3)

        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
    }

    @Test("舊連線晚到的事件:A→B→A 之後,第一個 A 連線的事件不會被當成新的 A")
    func staleConnectionEventsAreDropped() async throws {
        let host = base.host()
        let (model, _) = base.makeModel(host)
        _ = model.failoverStatus(of: host.id)
        let oldA = model.makeDialEventSink(for: slot(host, 0))
        oldA(.dialStalled)   // A → B
        try await drain(model, sent: 1)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 1).id)
        let sinkB = model.makeDialEventSink(for: slot(host, 1))
        sinkB(.dialStalled)   // B → A
        try await drain(model, sent: 2)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
        _ = model.makeDialEventSink(for: slot(host, 0))   // 新的 A 連線

        oldA(.dialStalled)   // 舊 A 晚到
        try await drain(model, sent: 3)

        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id, "舊連線的事件被當成新連線的,誤換組")
    }

    @Test("架構守門:處理撥號事件只有一個消費者(沒有每事件一個 Task)")
    func singleConsumer() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appending(path: "src/PurrdrFeatures/HostsModel.swift"), encoding: .utf8)
        let calls = source.components(separatedBy: "handleDialEvent(").count - 1
        #expect(calls == 2, "handleDialEvent 只該有定義與消費者一處呼叫,現在是 \(calls)")
        #expect(!source.contains("Task { @MainActor in self?.handleDialEvent"), "每事件開一個 Task 不保序")
        #expect(source.components(separatedBy: "for await envelope in stream").count - 1 == 1)
    }

    // MARK: 接線:HostAdapters 兩處 attachDialEvents

    final class Recorded: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(ConnectionSlot, DialEvent)] = []
        var all: [(ConnectionSlot, DialEvent)] { lock.withLock { stored } }
        func add(_ slot: ConnectionSlot, _ event: DialEvent) { lock.withLock { stored.append((slot, event)) } }
    }

    func environment(
        _ recorded: Recorded, access: HostServiceAccess, channel: any HostChannel = InertHostChannel()
    ) -> HostAdapterEnvironment {
        var environment = HostAdapterEnvironment(
            makeChannel: { _, _, _ in channel }, credentials: HostCredentials(), hostService: access, pushService: nil,
            traffic: HostTrafficWiring(meter: { nil }), diagnostics: .system(category: "test"),
            recordOperatingSystem: { _, _ in }, consent: InMemoryHostWriteConsentStore(),
            leftoverClearers: HostLeftoverClearers.production)
        environment.dialEvents = { slot in { recorded.add(slot, $0) } }
        return environment
    }

    @Test("HTTPS:adapter 建立的連線接上撥號事件,連一次收到 connected,slot 是這一組")
    func httpsAdapterWiresDialEvents() async throws {
        let host = HostConfiguration(name: "Box", hostService: HostServiceAddress(host: "box.tail1234.ts.net", port: 443)!)
        let recorded = Recorded()
        let access = HostServiceAccess.ungated(tokens: InMemoryDeviceTokenStore()) { _, _ in
            HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" })
        }
        let adapter = HTTPSHostAdapter(environment: environment(recorded, access: access))
        let connection = try #require(adapter.connection(for: host) as? HTTPSHostConnection)

        _ = try await connection.hostServiceInfo()

        #expect(recorded.all.map(\.1) == [.connected])
        #expect(recorded.all.first?.0 == ConnectionSlot(host: host.id, connection: host.currentConnectionID))
    }

    @Test("中繼:adapter 建立的中繼連線也接上撥號事件")
    func relayAdapterWiresDialEvents() async throws {
        let address = RelayAddress(
            keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!
        let host = HostConfiguration(name: "Relay", connection: .relay(address))
        let recorded = Recorded()
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(),
            makeRelayConnection: { _, _ in HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" }) })
        let adapter = HTTPSHostAdapter(environment: environment(recorded, access: access))
        let connection = try #require(adapter.connection(for: host) as? HTTPSHostConnection)

        _ = try await connection.hostServiceInfo()

        #expect(recorded.all.map(\.1) == [.connected])
        #expect(recorded.all.first?.0 == ConnectionSlot(host: host.id, connection: host.currentConnectionID))
    }

    @Test("SSH 橋接:adapter 建立的橋接連線接上撥號事件;通道失敗時收到 dialFailed,slot 正確")
    func sshBridgeAdapterWiresDialEvents() async throws {
        let host = HostConfiguration(name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"), operatingSystem: .macOS)
        let tokens = InMemoryDeviceTokenStore()
        try tokens.setDeviceToken("token", for: host.id, connection: host.currentConnectionID)
        let recorded = Recorded()
        let adapter = SSHHostAdapter(environment: environment(recorded, access: HostServiceAccess.ungated(tokens: tokens)))
        let connection = try #require(adapter.capabilities(for: host).hostServiceConnection.value)

        _ = try? await connection.hostServiceInfo()

        #expect(recorded.all.map(\.1) == [.dialFailed(.actionRequired)], "通道丟 unsupported,連線層照 DialFailure.classify 分類")
        #expect(recorded.all.first?.0 == ConnectionSlot(host: host.id, connection: host.currentConnectionID))
    }

    @Test("UI 測試替身:`-demoFailover` 連不上的橋接組也要送出 dialFailed,備援才有訊號")
    func uiTestingUnreachableBridgeReportsDialFailed() async throws {
        let host = HostConfiguration(name: "Failover", endpoint: SSHEndpoint(host: "failover-box.invalid", username: "demo"), operatingSystem: .macOS)
        let recorded = Recorded()
        let access = HostServiceAccess.uiTesting(unreachableBridgeHosts: [host.id])
        let adapter = SSHHostAdapter(environment: environment(recorded, access: access))
        let connection = try #require(adapter.capabilities(for: host).hostServiceConnection.value)

        _ = try? await connection.hostServiceInfo()

        #expect(recorded.all.map(\.1) == [.dialFailed(.unreachable)])
        #expect(recorded.all.first?.0 == ConnectionSlot(host: host.id, connection: host.currentConnectionID))
    }

    // MARK: 守門:所有連線工廠路徑都送出撥號事件

    struct FactoryPath: Sendable, CustomTestStringConvertible {
        let name: String
        let run: @MainActor @Sendable (DialEventDeliveryTests, Recorded) async throws -> [DialEvent]
        var testDescription: String { name }
    }

    /// 每條「建立連線」的路徑(正式與 UI 測試替身)至少要送出一個撥號事件;
    /// 路徑新增時加一列。`attachDialEvents` 是 `HostConnection` 的必要成員,沒接線的型別編譯不過,這裡再驗各路徑真的送得出來。
    nonisolated static let factoryPaths: [FactoryPath] = [
        FactoryPath(name: "HTTPS(正式工廠換成記憶體傳輸)") { t, r in
            let host = HostConfiguration(name: "Box", hostService: HostServiceAddress(host: "box.tail1234.ts.net", port: 443)!)
            let access = HostServiceAccess.ungated(tokens: InMemoryDeviceTokenStore()) { _, _ in
                HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" })
            }
            return try await t.events(r, try #require(HTTPSHostAdapter(environment: t.environment(r, access: access)).connection(for: host)), host: host)
        },
        FactoryPath(name: "HTTPS(UI 測試替身)") { t, r in
            let host = HostConfiguration(name: "Box", hostService: HostServiceAddress(host: "box.tail1234.ts.net", port: 443)!)
            let access = HostServiceAccess.uiTesting(base: HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" }))
            return try await t.events(r, try #require(HTTPSHostAdapter(environment: t.environment(r, access: access)).connection(for: host)), host: host)
        },
        FactoryPath(name: "中繼(正式工廠換成記憶體傳輸)") { t, r in
            let host = t.relayHost()
            let access = HostServiceAccess.ungated(
                tokens: InMemoryDeviceTokenStore(),
                makeRelayConnection: { _, _ in HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" }) })
            return try await t.events(r, try #require(HTTPSHostAdapter(environment: t.environment(r, access: access)).connection(for: host)), host: host)
        },
        FactoryPath(name: "中繼(UI 測試假中繼)") { t, r in
            let host = t.relayHost()
            let access = HostServiceAccess.uiTesting(base: HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" }), relayFakes: true)
            return try await t.events(r, try #require(HTTPSHostAdapter(environment: t.environment(r, access: access)).connection(for: host)), host: host)
        },
        FactoryPath(name: "SSH 橋接(正式:通道失敗)") { t, r in
            let host = t.sshHost()
            let adapter = SSHHostAdapter(environment: t.environment(r, access: HostServiceAccess.ungated(tokens: try t.tokens(for: host))))
            return try await t.events(r, try #require(adapter.capabilities(for: host).hostServiceConnection.value), host: host)
        },
        FactoryPath(name: "SSH 橋接(UI 測試替身:正常)") { t, r in
            let host = t.sshHost()
            let access = HostServiceAccess.uiTesting(base: HTTPSHostConnection(transport: InMemoryHostService(), deviceToken: { "token" }))
            let adapter = SSHHostAdapter(environment: t.environment(r, access: access))
            return try await t.events(r, try #require(adapter.capabilities(for: host).hostServiceConnection.value), host: host)
        },
        FactoryPath(name: "SSH 橋接(UI 測試替身:連不上)") { t, r in
            let host = t.sshHost()
            let access = HostServiceAccess.uiTesting(unreachableBridgeHosts: [host.id])
            let adapter = SSHHostAdapter(environment: t.environment(r, access: access))
            return try await t.events(r, try #require(adapter.capabilities(for: host).hostServiceConnection.value), host: host)
        },
        FactoryPath(name: "Demo 主機") { t, r in
            let demo = DemoHostAdapter(
                channel: InertHostChannel(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore(),
                hostServiceTransport: InMemoryHostService(), dialEvents: { slot in { r.add(slot, $0) } })
            return try await t.events(r, try #require(demo.demoHostCapabilities().hostServiceConnection.value), host: t.sshHost())
        },
        FactoryPath(name: "示範主機(Studio Mac、Build Box)") { t, r in
            let demo = DemoHostAdapter(
                channel: InertHostChannel(), files: UnsupportedHostFileFetcher(), consent: InMemoryHostWriteConsentStore(),
                dialEvents: { slot in { r.add(slot, $0) } })
            let capabilities = demo.companionCapabilities(channel: InertHostChannel(), hostService: InMemoryHostService())
            return try await t.events(r, try #require(capabilities.hostServiceConnection.value), host: t.sshHost())
        },
    ]

    func relayHost() -> HostConfiguration {
        let address = RelayAddress(
            keyHash: String(repeating: "1a", count: 32), hostPublicKey: String(repeating: "ab", count: 32), relayURL: "https://r.workers.dev")!
        return HostConfiguration(name: "Relay", connection: .relay(address))
    }

    func sshHost() -> HostConfiguration {
        HostConfiguration(name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"), operatingSystem: .macOS)
    }

    func tokens(for host: HostConfiguration) throws -> InMemoryDeviceTokenStore {
        let tokens = InMemoryDeviceTokenStore()
        try tokens.setDeviceToken("token", for: host.id, connection: host.currentConnectionID)
        return tokens
    }

    /// 用連線做一次需要撥號的呼叫(結果不重要),回傳送出的事件。
    func events(_ recorded: Recorded, _ connection: any HostConnection, host: HostConfiguration) async throws -> [DialEvent] {
        _ = try? await connection.hostServiceVersion()
        _ = try? await connection.readSnapshot()   // 替身有的自己回版本、不撥號;要讓請求落到底層連線才算撥號
        return recorded.all.map(\.1)
    }

    @Test("每條連線工廠路徑都會送出撥號事件,備援才有訊號", arguments: factoryPaths)
    func everyFactoryPathEmitsDialEvents(path: FactoryPath) async throws {
        let recorded = Recorded()
        let events = try await path.run(self, recorded)
        #expect(!events.isEmpty, "\(path.name) 建立的連線沒有送出任何撥號事件")
    }
}
#endif
