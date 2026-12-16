import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 審查修正的守門(purrdr.ios#903、#931):主機身分 pin 的記錄與保留規則、畫面文字不重複解析。
@MainActor
@Suite("主機身分 pin:記錄與保留")
struct HostIdentityPinRecordingTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!
    static let oldPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
    static let newPin = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))

    private func makeModel(with host: HostConfiguration) -> (HostsModel, MemoryHostStore) {
        let store = MemoryHostStore()
        store.hosts = [host]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        return (model, store)
    }

    @Test("需要重新確認且已有舊 pin:新看到的身分覆寫舊 pin 並存檔")
    func reconfirmationOverwritesOldPin() {
        var host = HostConfiguration(name: "Studio", hostService: Self.address)
        host = host.settingIdentityPin(Self.oldPin, for: host.currentConnectionID)
        host = host.settingNeedsReconfirmation(true, for: host.currentConnectionID)
        let (model, store) = makeModel(with: host)

        model.recordHostIdentity(Self.newPin, at: ConnectionSlot(host: host.id, connection: host.currentConnectionID))

        #expect(model.hosts.first?.currentIdentityPin == Self.newPin)
        #expect(store.hosts.first?.currentIdentityPin == Self.newPin)
    }

    @Test("不需要重新確認:既有 pin 不被覆寫;還沒有 pin 時才記下")
    func existingPinIsNotOverwrittenWithoutReconfirmation() {
        var host = HostConfiguration(name: "Studio", hostService: Self.address)
        host = host.settingIdentityPin(Self.oldPin, for: host.currentConnectionID)
        let (model, store) = makeModel(with: host)

        model.recordHostIdentity(Self.newPin, at: ConnectionSlot(host: host.id, connection: host.currentConnectionID))

        #expect(model.hosts.first?.currentIdentityPin == Self.oldPin)
        #expect(store.hosts.first?.currentIdentityPin == Self.oldPin)

        let fresh = HostConfiguration(name: "Fresh", hostService: Self.address)
        let (freshModel, _) = makeModel(with: fresh)
        freshModel.recordHostIdentity(Self.newPin, at: ConnectionSlot(host: fresh.id, connection: fresh.currentConnectionID))
        #expect(freshModel.hosts.first?.currentIdentityPin == Self.newPin)
    }

    @Test("儲存:測試連線沒回報身分時保留既有 pin")
    func saveKeepsPinWhenTestReportsNoIdentity() async throws {
        let tokens = InMemoryDeviceTokenStore()
        var existing = HostConfiguration(name: "Studio", hostService: Self.address)
        existing = existing.settingIdentityPin(Self.oldPin, for: existing.currentConnectionID)
        try tokens.setDeviceToken("token-ok", for: existing.id, connection: existing.currentConnectionID)
        let connection = FakeHostConnection()  // 不是 HTTPSHostConnection:沒有身分釘選,測試不會回報身分
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        let access = HostServiceAccess.ungated(tokens: tokens, deviceName: "iPhone") { _, _ in connection }
        let flow = HostConnectionFlow(
            store: MemoryHostStore(), existing: existing, credentials: HostCredentials(), hostService: access,
            makeChannel: ChannelFactory().make, sleep: RecordingSleeper().sleep)
        let draft = HostConnectionDraft(name: "Studio", connection: .https(Self.address, pairingCode: nil))

        await flow.test(draft)
        guard case .connected = flow.phase else {
            Issue.record("沒有連上:\(flow.phase)")
            return
        }
        let saved = try #require(flow.save(draft))

        #expect(saved.currentIdentityPin == Self.oldPin)
    }

    @Test("同一段畫面文字重複送入:只解析一次;文字變了才再解析")
    func screenTextIsParsedOnlyWhenChanged() {
        let model = PaneTerminalModel(
            client: PaneTerminalClient(channel: InertHostChannel()), paneID: "w1:p1", title: "Pane", sleep: RecordingSleeper().sleep)

        model.setScreenText("hello")
        model.setScreenText("hello")
        model.setScreenText("hello")
        #expect(model.screenParseCount == 1)

        model.setScreenText("world")
        #expect(model.screenParseCount == 2)
    }
}
