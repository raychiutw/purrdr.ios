import Foundation
import Synchronization
import PurrdrCore
import PurrdrTestSupport
@testable import PurrdrFeatures
import Testing

/// 刪除中繼主機的收尾(#1216、purrdr.host#ADR-0032):不經後台;主機這一端先做,最後清掉這台裝置的 app 金鑰;任何一步失敗或卡住都不擋刪除。
@MainActor
@Suite("刪除中繼主機的收尾")
struct RelayRemovalTests {
    static let address = RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))!

    final class Calls: Sendable {
        private let log = Mutex<[String]>([])
        var all: [String] { log.withLock { $0 } }
        func add(_ entry: String) { log.withLock { $0.append(entry) } }
    }

    // MARK: 收尾

    @Test("主機這一端先做,最後清 app 金鑰")
    func hostStepsBeforeClearingTheKey() async {
        let calls = Calls()
        let cleanup = RelayRemovalCleanup(clearAppKey: { calls.add("clearKey") })

        await cleanup.run(hostSteps: { calls.add("host") })

        #expect(calls.all == ["host", "clearKey"])
    }

    @Test("沒有主機這一端的步驟(沒有裝置權杖):直接清 app 金鑰")
    func noHostSteps() async {
        let calls = Calls()

        await RelayRemovalCleanup(clearAppKey: { calls.add("clearKey") }).run(hostSteps: nil)

        #expect(calls.all == ["clearKey"])
    }

    @Test("主機這一端卡住:期限到就往下,app 金鑰一定會清")
    func stuckHostStepsDoNotBlock() async {
        let calls = Calls()
        var cleanup = RelayRemovalCleanup(clearAppKey: { calls.add("clearKey") })
        cleanup.hostStepsDeadline = .milliseconds(50)

        await cleanup.run(hostSteps: { try? await Task.sleep(for: .seconds(60)) })

        #expect(calls.all == ["clearKey"])
    }

    // MARK: 經 HostsModel 刪除

    func makeModel(
        keys: InMemoryRelayAppKeyStore = InMemoryRelayAppKeyStore()
    ) -> (HostsModel, MemoryHostStore, HostConfiguration, InMemoryRelayAppKeyStore) {
        let host = HostConfiguration(name: "Studio", connection: .relay(Self.address))
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: HostServiceAccess.ungated(relayAppKeys: keys), makeChannel: ChannelFactory().make)
        model.load()
        return (model, store, host, keys)
    }

    @Test("刪除中繼主機:主機照樣刪掉,這台裝置的 app 金鑰也清掉(沒有裝置權杖時沒有主機這一端的步驟)")
    func removalClearsTheAppKey() async throws {
        let keys = InMemoryRelayAppKeyStore()
        let (model, store, host, _) = makeModel(keys: keys)
        try keys.setAppKey(String(repeating: "7a", count: 32), for: host.id)

        _ = try await model.delete(host.id)
        for _ in 0..<500 where (try? keys.appKey(for: host.id)) != nil { await Task.yield() }

        #expect(store.hosts.isEmpty)
        #expect(try keys.appKey(for: host.id) == nil)
    }

    @Test("沒有中繼執行設定的組合:照樣刪除主機、不留 app 金鑰")
    func removalWithoutRuntime() async throws {
        let (model, store, host, keys) = makeModel()
        try keys.setAppKey("aa", for: host.id)

        _ = try await model.delete(host.id)
        for _ in 0..<500 where (try? keys.appKey(for: host.id)) != nil { await Task.yield() }

        #expect(store.hosts.isEmpty)
        #expect(try keys.appKey(for: host.id) == nil)
    }
}
