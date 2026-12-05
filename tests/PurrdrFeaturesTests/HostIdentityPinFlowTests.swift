import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// #903:HTTPS 主機的身分釘選在連線流程(新增、編輯)的行為。
/// 連線本身的比對規則在核心測試(`HostIdentityTests`);這裡用假的「主機」依釘選決定回應,驗證流程接線:
/// 首次連線記下公鑰、存檔帶著它、之後不符就停在主機身分確認(沿用 SSH 的 `hostKeyChanged` 階段)。
@MainActor
@Suite("HTTPS 主機身分釘選的連線流程")
struct HostIdentityPinFlowTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!
    static let hostPin = HostIdentityPin(signingPublicKey: String(repeating: "ab", count: 32))!
    static let otherPin = HostIdentityPin(signingPublicKey: String(repeating: "cd", count: 32))!

    /// 主機的公鑰是 `hostPin`:沒釘選就把它交給 `onFirstSeen`、相同通過、不同丟 `hostIdentityChanged`。
    /// `seenPins` 是每次建立連線時帶進來的釘選。
    @MainActor
    final class SimulatedHost {
        var seenPins: [HostIdentityPin?] = []
        var supportsIdentity = true
        private var pool: [any HostConnection] = []

        static func make() async -> SimulatedHost {
            let host = SimulatedHost()
            for _ in 0..<3 { host.pool.append(await HostServiceConnections.healthy()) }
            return host
        }

        func access() -> HostServiceAccess {
            HostServiceAccess(
                tokens: InMemoryDeviceTokenStore(), pairing: HostServicePairing(http: FakeHostServiceHTTP()), deviceName: "iPhone",
                makeConnection: { _, _ in FakeHostConnection() },
                makeGuardedConnection: { [self] _, identity, _ in
                    seenPins.append(identity.pinned)
                    guard supportsIdentity else { return pool.removeFirst() }
                    if let pinned = identity.pinned, pinned != HostIdentityPinFlowTests.hostPin {
                        return FailingHostConnection(
                            error: HostServiceError.hostIdentityChanged(
                                presented: HostIdentityPinFlowTests.hostPin.fingerprint, pinned: pinned.fingerprint))
                    }
                    if identity.pinned == nil { identity.onFirstSeen(HostIdentityPinFlowTests.hostPin) }
                    return pool.removeFirst()
                })
        }
    }

    private func flow(store: MemoryHostStore, host: SimulatedHost, existing: HostConfiguration? = nil) -> HostConnectionFlow {
        HostConnectionFlow(
            store: store, existing: existing, credentials: HostCredentials(), hostService: host.access(), makeChannel: ChannelFactory().make)
    }

    private static let draft = HostConnectionDraft(name: "Studio", connection: .https(address, pairingCode: "K7QM-2XPA"))

    @Test("首次配對:連線看到的公鑰記下來,存檔時寫進主機設定")
    func firstPairingRecordsPin() async throws {
        let store = MemoryHostStore()
        let host = await SimulatedHost.make()
        let flow = flow(store: store, host: host)

        await flow.test(Self.draft)
        await Task.yield()

        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
        #expect(host.seenPins == [nil])
        let saved = try #require(flow.save(Self.draft))
        #expect(saved.hostIdentityPin == Self.hostPin)
        #expect(store.hosts.first?.hostIdentityPin == Self.hostPin)
    }

    @Test("編輯已存的主機:同一個位址帶著原來的釘選連線,通過後存檔保留它")
    func editingKeepsPin() async throws {
        let store = MemoryHostStore()
        var existing = HostConfiguration(name: "Studio", hostService: Self.address)
        existing.hostIdentityPin = Self.hostPin
        store.hosts = [existing]
        let host = await SimulatedHost.make()
        let flow = flow(store: store, host: host, existing: existing)

        await flow.test(Self.draft)

        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
        #expect(host.seenPins == [Self.hostPin])
        #expect(try #require(flow.save(Self.draft)).hostIdentityPin == Self.hostPin)
    }

    @Test("公鑰不符:停在主機身分確認(兩邊指紋),不能儲存,也不會記下新的公鑰")
    func mismatchBlocks() async throws {
        let store = MemoryHostStore()
        var existing = HostConfiguration(name: "Studio", hostService: Self.address)
        existing.hostIdentityPin = Self.otherPin
        store.hosts = [existing]
        let host = await SimulatedHost.make()
        let flow = flow(store: store, host: host, existing: existing)

        await flow.test(Self.draft)

        #expect(flow.phase == .hostKeyChanged(presented: Self.hostPin.fingerprint, pinned: Self.otherPin.fingerprint))
        #expect(flow.save(Self.draft) == nil)
        #expect(store.hosts.first?.hostIdentityPin == Self.otherPin)
    }

    @Test("換了位址就是另一台主機:不帶舊釘選,存檔記新的")
    func newAddressResetsPin() async throws {
        let store = MemoryHostStore()
        var existing = HostConfiguration(name: "Studio", hostService: Self.address)
        existing.hostIdentityPin = Self.otherPin
        store.hosts = [existing]
        let host = await SimulatedHost.make()
        let flow = flow(store: store, host: host, existing: existing)
        let moved = HostConnectionDraft(name: "Studio", connection: .https(HostServiceAddress("new.tail1234.ts.net")!, pairingCode: "K7QM-2XPA"))

        await flow.test(moved)
        await Task.yield()

        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
        #expect(host.seenPins == [nil])
        #expect(try #require(flow.save(moved)).hostIdentityPin == Self.hostPin)
    }

    @Test("主機不支援身分(舊版主機服務):維持現狀,連得上、存檔沒有釘選")
    func unsupportedHostKeepsStatusQuo() async throws {
        let host = await SimulatedHost.make()
        host.supportsIdentity = false
        let flow = flow(store: MemoryHostStore(), host: host)

        await flow.test(Self.draft)
        await Task.yield()

        guard case .connected = flow.phase else { Issue.record("沒有連上:\(flow.phase)"); return }
        #expect(try #require(flow.save(Self.draft)).hostIdentityPin == nil)
    }
}
