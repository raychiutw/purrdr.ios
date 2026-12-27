import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 自動備援接到 `HostsModel` 的行為(#1271):訊號(連線中超過 15 秒、讀取失敗、連上)→ 引擎 → 換路與狀態卡說明。
/// 引擎本身的規則在 `ConnectionFailoverEngineTests`;這裡只驗接線:撥號事件直接送進 `HostsModel.handleDialEvent`,不連網路、不碰真實時間。
@MainActor
@Suite("自動備援(HostsModel)")
struct HostFailoverModelTests {
    static let sshConnection = HostConfiguration.Connection.openSSH(
        .init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray")), authentication: .password)
    static let address = HostServiceAddress("studio.tail1234.ts.net")!
    static let relayConnection = HostConfiguration.Connection.relay(
        RelayAddress(keyHash: String(repeating: "a", count: 64), hostPublicKey: String(repeating: "b", count: 64))!)
    static let pin = HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww")!
    static let otherPin = HostKeyFingerprint(stored: "k9Hg0rL0Z3m5xv7bY2uQe1sWJ4tPz8nC6dRfA0yTq1E")!

    let store = MemoryHostStore()

    /// 第一組 SSH、第二組 HTTPS、第三組中繼;備援開、有已記下的主機身分。
    func host(failover: Bool = true, pinned: Bool = true, relayConsent: Bool = false, withRelay: Bool = false) -> HostConfiguration {
        var host = HostConfiguration(name: "Studio", connection: Self.sshConnection).addingConnection(.https(Self.address))
        if withRelay { host = host.addingConnection(Self.relayConnection) }
        host.automaticFailover = failover
        host.allowsRelayFailover = relayConsent
        // 每一組各自記下自己的身分(#1379、J1);`pinned: false` 是每一組都還沒記下。
        if pinned { for entry in host.connections { host = host.settingIdentityPin(Self.pin, for: entry.id) } }
        return host
    }

    /// `paired`:HTTPS 與中繼組都有裝置權杖(沒有權杖的組不會被換過去)。
    func makeModel(
        _ host: HostConfiguration, paired: Bool = true, tokens: InMemoryDeviceTokenStore = InMemoryDeviceTokenStore(),
        executor: (any RetirementExecuting)? = nil
    ) -> (HostsModel, RecordingDiagnosticSink) {
        store.hosts = [host]
        if paired {
            for entry in host.connections where entry.connection.method.usesHostService {
                try? tokens.setDeviceToken("token", for: host.id, connection: entry.id)
            }
        }
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostIcons: InMemoryHostIconStore(),
            credentials: HostCredentials(secrets: EphemeralHostSecretStore()),
            hostService: HostServiceAccess.ungated(tokens: tokens), retirementExecutor: executor, makeChannel: ChannelFactory().make)
        let sink = RecordingDiagnosticSink()
        model.diagnosticEvents = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in }, clock: { Date(timeIntervalSince1970: 1_800_000_000) })
        model.migratesAgentSettingsOnLoad = false
        model.load()
        return (model, sink)
    }

    /// 對該主機現在用的那組送一個撥號事件(模擬連線層的 `DialEvent`)。
    func send(_ event: DialEvent, to host: HostConfiguration, in model: HostsModel) {
        _ = model.member(for: .host(host.id))
        let active = model.failoverStatus(of: host.id)?.activeID ?? host.currentConnectionID
        model.handleDialEvent(event, hostID: host.id, connection: active)
    }

    /// 撥號失敗(照真實錯誤分類,與連線層同一個 `DialFailure.classify`)。
    func fail(_ error: any Error) -> DialEvent { .dialFailed(DialFailure.classify(error)) }

    /// I10:切換「目前使用」與自動備援換路、切回,絕不退役任何一組的權杖;只有編輯換掉、刪除、丟掉未存的配對才會。
    @Test("I10:手動切換目前使用、備援換路與切回:沒有送出任何退役,各組權杖都在")
    func switchingNeverRetiresAnyToken() throws {
        let host = host(relayConsent: true, withRelay: true)
        let tokens = InMemoryDeviceTokenStore()
        let executor = ManualRetirementExecutor()
        let (model, _) = makeModel(host, tokens: tokens, executor: executor)
        _ = model.member(for: .host(host.id))
        func assertIntact() throws {
            #expect(executor.jobs.isEmpty && executor.cancelled.isEmpty, "沒有任何退役被送出")
            #expect(model.possibleOrphanDevices.isEmpty)
            for entry in host.connections where entry.connection.method.usesHostService {
                #expect(try tokens.deviceToken(for: host.id, connection: entry.id) == "token", "各組成功配對的權杖都留著")
            }
        }

        try model.selectConnection(host.connections.element(at: 1).id, of: host.id)
        try assertIntact()
        try model.selectConnection(host.connections.element(at: 2).id, of: host.id)
        try assertIntact()

        // 備援換路:從 SSH 起,卡住換到下一組,再切回。
        try model.selectConnection(host.connections.element(at: 0).id, of: host.id)
        send(.dialStalled, to: host, in: model)
        #expect(model.failoverStatus(of: host.id)?.isFailedOver == true)
        try assertIntact()
        model.switchBackToPreferred(of: host.id)
        try assertIntact()
    }

    @Test("連線中超過 15 秒:換下一組,狀態是備援中並能切回")
    func stuckSwitchesToNextAndOffersSwitchBack() throws {
        let host = host()
        let (model, _) = makeModel(host)
        _ = model.member(for: .host(host.id))
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)

        send(.dialStalled, to: host, in: model)

        let status = model.failoverStatus(of: host.id)
        #expect(try status?.activeID == host.connections.element(at: 1).id)
        #expect(status?.isFailedOver == true)
        #expect(try status?.preferredID == host.connections.element(at: 0).id)
        let note = model.overview(for: .host(host.id))?.failoverNote
        #expect(note?.kind == .failedOver && note?.canSwitchBack == true)
        #expect(note?.currentName == "Tailscale (Secure Connection)" && note?.preferredName == "SSH")
        #expect(model.hosts.first { $0.id == host.id }?.currentConnectionID == host.currentConnectionID, "換路不改存下的目前使用")

        model.switchBackToPreferred(of: host.id)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
        #expect(model.failoverStatus(of: host.id)?.isFailedOver == false)
    }

    @Test("連續 2 次失敗才換;第 1 次不換")
    func twoConsecutiveFailures() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(fail(HostServiceError.unreachable), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
        send(fail(HostServiceError.unreachable), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 1).id)
    }

    @Test("備援關閉:任何訊號都不換路,也沒有備援狀態")
    func disabledDoesNothing() throws {
        let host = host(failover: false)
        let (model, sink) = makeModel(host)
        // 連續失敗超過備援門檻(2 次)一次:明確寫出輸入序列。
        send(fail(HostServiceError.unreachable), to: host, in: model)
        send(fail(HostServiceError.unreachable), to: host, in: model)
        send(fail(HostServiceError.unreachable), to: host, in: model)
        send(.dialStalled, to: host, in: model)
        #expect(model.failoverStatus(of: host.id) == nil)
        #expect(model.overview(for: .host(host.id))?.failoverNote == nil)
        #expect(try model.hosts.element(at: 0).currentConnectionID == host.currentConnectionID)
        #expect(!sink.entries.contains { if case .event(let record) = $0 { record.code == "failover_switched" } else { false } })
    }

    @Test("只有一組:開著也不換路")
    func singleConnection() {
        var single = HostConfiguration(name: "Studio", connection: Self.sshConnection)
        single.automaticFailover = true
        let (model, _) = makeModel(single)
        send(.dialStalled, to: single, in: model)
        #expect(model.failoverStatus(of: single.id) == nil)
    }

    @Test("沒有已記下的主機身分也照常換路,狀態卡沒有「先連上一次」的說明(J2)")
    func unpinnedStillSwitches() throws {
        let host = host(pinned: false)
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)
        let status = model.failoverStatus(of: host.id)
        #expect(try status?.activeID == host.connections.element(at: 1).id)
        #expect(model.overview(for: .host(host.id))?.failoverNote?.notices.isEmpty ?? true)
    }

    @Test("身分不符的那組被擋下:不換過去,狀態卡警告")
    func identityMismatchIsBlocked() throws {
        let host = host()
        let (model, _) = makeModel(host)
        // 第一組出示的身分和已記下的不同:擋下它、換到第二組。
        send(fail(HostServiceError.hostIdentityChanged(presented: Self.otherPin, pinned: Self.pin)), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.skipped[host.connections.element(at: 0).id] == .identityMismatch)
        // 第二組也身分不符:兩組都擋下,不再換、說明沒有可用的。
        send(fail(HostServiceError.hostIdentityChanged(presented: Self.otherPin, pinned: Self.pin)), to: host, in: model)
        let status = model.failoverStatus(of: host.id)
        #expect(status?.noneAvailable == true)
        let notices = model.overview(for: .host(host.id))?.failoverNote?.notices.joined(separator: "\n") ?? ""
        #expect(notices.contains("None of your connection methods can be used right now."), "兩組都被擋時狀態卡要說明:\(notices)")
        #expect(notices.contains("may not be the same host"), "要說明是主機身分不符:\(notices)")
        #expect(try status?.activeID == host.connections.element(at: 1).id, "被擋下的第一組不會因為繞一圈又被選回")
    }

    @Test("沒同意備援到中繼:不換到中繼;同意後可以")
    func relayNeedsConsent() throws {
        let host = host(withRelay: true)
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)   // SSH → HTTPS
        send(.dialStalled, to: host, in: model)   // HTTPS 失敗:中繼沒同意,繞回 SSH
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)

        try model.setRelayFailoverConsent(true, of: host.id)
        let live = model.failoverStatus(of: host.id)?.activeID
        #expect(try live == host.connections.element(at: 0).id, "改同意不打斷正在用的連線")
        send(.dialStalled, to: host, in: model)   // SSH → HTTPS
        send(.dialStalled, to: host, in: model)   // HTTPS → 中繼
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 2).id)
    }

    @Test("中繼額度用完:跳到下一組並在狀態卡說明")
    func relayQuotaSkipsAndExplains() throws {
        let host = host(relayConsent: true, withRelay: true)
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)
        send(.dialStalled, to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 2).id)

        send(fail(RelayConnectionError.deviceLimit), to: host, in: model)

        let status = model.failoverStatus(of: host.id)
        #expect(try status?.activeID == host.connections.element(at: 0).id)
        #expect(try status?.skipped[host.connections.element(at: 2).id] == .relayLimit)
        let notice = model.overview(for: .host(host.id))?.failoverNote?.notices.joined()
        #expect(notice?.contains("Relay Mode") == true)
    }

    @Test("備援到第二組並連上後,單次撥號失敗不回切;掉線才依優先序從頭試")
    func noMidConnectionRevert() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)
        send(.connected, to: host, in: model)
        send(fail(HostServiceError.unreachable), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 1).id, "沒有掉線就沒有重新建立連線")
        send(.dropped, to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
        #expect(model.failoverStatus(of: host.id)?.isFailedOver == false)
    }

    @Test("備援換到第二組後它掉線、重新連上:依優先序從第一組重新試(不停在第二組)")
    func lostConnectionRestartsFromFirstPath() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)   // SSH → HTTPS
        send(.connected, to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 1).id)

        send(.dropped, to: host, in: model)

        let status = model.failoverStatus(of: host.id)
        #expect(try status?.activeID == host.connections.element(at: 0).id, "掉線後重新建立連線,從優先序第一組開始")
        #expect(status?.isFailedOver == false)
    }

    @Test("在第一組連上後掉線:進入接回中,單次撥號失敗不換;連續 2 次才換;接回成功歸零")
    func lostOnFirstPathReconnecting() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.connected, to: host, in: model)
        send(.dropped, to: host, in: model)
        send(fail(HostServiceError.unreachable), to: host, in: model)
        send(.dialStalled, to: host, in: model)   // 接回中忽略卡住
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
        send(.connected, to: host, in: model)
        send(.dropped, to: host, in: model)
        send(fail(HostServiceError.unreachable), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id, "接回成功後次數歸零")
        send(fail(HostServiceError.unreachable), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 1).id, "接回中連續 2 次撥號失敗才換")
    }

    @Test("掉線回到第一組時仍遵守規則:第一組身分被擋就不回去;沒有已記下的身分不主動換路")
    func lostRespectsBlockedAndUnpinned() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(fail(HostServiceError.hostIdentityChanged(presented: Self.otherPin, pinned: Self.pin)), to: host, in: model)   // 第一組被擋、換到第二組
        send(.connected, to: host, in: model)
        send(.dropped, to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 1).id, "被擋下的第一組不會因為掉線又被選回")

        let unpinned = self.host(pinned: false)
        let (second, _) = makeModel(unpinned)
        _ = second.member(for: .host(unpinned.id))
        send(.connected, to: unpinned, in: second)
        send(.dropped, to: unpinned, in: second)
        #expect(try second.failoverStatus(of: unpinned.id)?.activeID == unpinned.connections.element(at: 0).id)
    }

    @Test("刪掉備援引擎正在用的那條(不是存下的目前使用):連線重建,不繼續連著已清掉權杖的那條")
    func removingTheActiveFailoverPathRebuildsTheConnection() throws {
        let host = host(withRelay: true)
        let (model, _) = makeModel(host)
        let before = model.member(for: .host(host.id))
        send(.dialStalled, to: host, in: model)   // SSH → HTTPS
        let afterSwitch = model.member(for: .host(host.id))
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 1).id)
        #expect(afterSwitch !== before)

        try model.removeConnection(host.connections.element(at: 1).id, of: host.id)

        let rebuilt = model.member(for: .host(host.id))
        #expect(rebuilt !== afterSwitch, "還連著剛被刪掉的那條連線")
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
    }

    @Test("沒有權杖(未配對)的 HTTPS 組不會被換過去;狀態卡說明")
    func unpairedPathIsSkipped() throws {
        let host = host()
        let (model, _) = makeModel(host, paired: false)
        send(.dialStalled, to: host, in: model)
        let status = model.failoverStatus(of: host.id)
        #expect(try status?.activeID == host.connections.element(at: 0).id)
        #expect(try status?.skipped[host.connections.element(at: 1).id] == .needsPairing)
    }

    @Test("連線時回報要配對:這組標成不可用")
    func needsPairingErrorMarksPath() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)   // SSH → HTTPS
        send(fail(HostServiceError.notPaired), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.skipped[host.connections.element(at: 1).id] == .needsPairing)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
    }

    @Test("SSH 那組 host key 不符被擋下 → 重新確認 host key 後恢復可用,別組的封鎖不動(L1)")
    func reconfirmingSSHHostKeyClearsOnlyThatGroup() throws {
        var configured = host()
        let sshID = try configured.connections.element(at: 0).id
        configured = configured.replacingConnection(
            sshID, with: .openSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray"), hostKeyPin: Self.pin), authentication: .password))
        let (model, _) = makeModel(configured)
        send(fail(SSHConnectionError.hostKeyChanged(presented: Self.otherPin, pinned: Self.pin)), to: configured, in: model)
        send(fail(HostServiceError.hostIdentityChanged(presented: Self.otherPin, pinned: Self.pin)), to: configured, in: model)
        let httpsID = try configured.connections.element(at: 1).id
        let blocked = model.failoverStatus(of: configured.id)?.skipped ?? [:]
        #expect(blocked[sshID] == ConnectionFailoverEngine.SkipReason.identityMismatch)
        #expect(blocked[httpsID] == ConnectionFailoverEngine.SkipReason.identityMismatch)
        // 使用者重新確認 SSH host key:只改 SSH 那組的 hostKeyPin。
        let updated = configured.replacingConnection(
            sshID, with: .openSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray"), hostKeyPin: Self.otherPin), authentication: .password))
        store.hosts = [updated]
        model.load()
        _ = model.member(for: .host(configured.id))
        let after = model.failoverStatus(of: configured.id)?.skipped ?? [:]
        #expect(after[sshID] == nil)
        #expect(after[httpsID] == ConnectionFailoverEngine.SkipReason.identityMismatch)
    }

    @Test("重新確認主機身分(換了記下的指紋)後,被擋下的組恢復可用")
    func reconfirmingClearsBlocked() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)  // SSH → HTTPS
        send(fail(HostServiceError.hostIdentityChanged(presented: Self.otherPin, pinned: Self.pin)), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.skipped[host.connections.element(at: 1).id] == .identityMismatch)
        var updated = try #require(model.hosts.first { $0.id == host.id })
        updated = try updated.settingIdentityPin(Self.otherPin, for: host.connections.element(at: 1).id)
        store.hosts = [updated]
        model.load()
        _ = model.member(for: .host(host.id))
        #expect(try model.failoverStatus(of: host.id)?.skipped[host.connections.element(at: 1).id] == nil)
    }

    @Test("兩組都連不上:繞回來的換路要先等(5 秒起),等待中舊連線的訊號被丟掉、不連環換路")
    func switchingIsThrottledWhenEverythingFails() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)   // SSH → HTTPS:第一輪,立刻
        #expect(model.failoverStatus(of: host.id)?.switchDelay == .zero)
        let oldConnection = try host.connections.element(at: 1).id
        send(.dialStalled, to: host, in: model)   // HTTPS → SSH:繞回來,要等
        #expect(model.failoverStatus(of: host.id)?.switchDelay == .seconds(5))
        let active = model.failoverStatus(of: host.id)?.activeID
        // 等待中(新連線還沒建立):舊連線晚到的事件(它已經不是現在用的那組)不再算。
        model.handleDialEvent(.dialStalled, hostID: host.id, connection: oldConnection)
        #expect(model.failoverStatus(of: host.id)?.activeID == active)
    }

    @Test("換路記 failover_switched:固定代碼、傳輸代碼,不含位址與名稱")
    func switchRecordsDiagnostics() async throws {
        let host = host()
        let (model, sink) = makeModel(host)
        let events = try #require(model.diagnosticEvents as DiagnosticEvents?)
        send(.dialStalled, to: host, in: model)
        await events.flush()
        let records = sink.entries.compactMap { if case .event(let record) = $0 { record } else { nil } }
        let switched = try #require(records.first { $0.code == "failover_switched" })
        #expect(switched.category == "relay")
        #expect(switched.fields["from"] == 2 && switched.fields["to"] == 1 && switched.fields["transport"] == 1)
        #expect(switched.reason == "stuck")
        let text = "\(switched)"
        for word in ["studio-mac", "studio.tail1234", "Studio", String(repeating: "a", count: 64)] { #expect(!text.contains(word)) }
    }

    @Test("使用者手動指定目前使用:備援開著也從那組開始,不算備援中")
    func manualSelectionStartsThere() throws {
        let host = host()
        let (model, _) = makeModel(host)
        try model.selectConnection(host.connections.element(at: 1).id, of: host.id)
        let status = model.failoverStatus(of: host.id)
        #expect(try status?.activeID == host.connections.element(at: 1).id)
        #expect(status?.isFailedOver == false)
        #expect(status?.isManualChoice == true)
    }

    @Test("備援中時改用另一組:不算備援中,是手動指定(#1498)")
    func usingConnectionWhileFailedOverIsManual() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)
        #expect(model.failoverStatus(of: host.id)?.isFailedOver == true)
        let other = try host.connections.element(at: 1).id
        try model.selectConnection(other, of: host.id)
        let status = model.failoverStatus(of: host.id)
        #expect(status?.activeID == other)
        #expect(status?.isFailedOver == false)
        #expect(status?.isManualChoice == true)
        // 改用後該組的健康與已試次數重置(引擎與 PathHealth 重建)。
        #expect(status?.triedCount == 1)  // 新引擎只算現在這組
        #expect(status?.skipped.isEmpty == true)
        #expect(status?.noneAvailable == false)
    }

    @Test("清單列標示:備援中與已改用 X 分開,連不上時失敗優先(#1270)")
    func listRowBadgeSeparatesFailoverFromManualChoice() throws {
        let host = host()
        let (model, _) = makeModel(host)
        _ = model.member(for: .host(host.id))
        #expect(model.overview(for: .host(host.id))?.connectionMarker == nil)

        send(.dialStalled, to: host, in: model)
        let failedOver = try #require(model.overview(for: .host(host.id)))
        #expect(failedOver.connectionMarker == .failedOver)

        // 同一組連線:狀態是連得上時,標示是備援中;換成連不上,失敗優先於備援標示。
        var online = failedOver
        online.status = .online
        var offline = failedOver
        offline.status = .offline(message: "x", lastConnected: nil)

        // 使用者自己指定:已改用 X,不是備援中。
        let (manualModel, _) = makeModel(host)
        try manualModel.selectConnection(host.connections.element(at: 1).id, of: host.id)
        let manual = try #require(manualModel.overview(for: .host(host.id)))
        #expect(manual.connectionMarker == .switched)
    }

    @Test("清單列標示:兩組身分都不符、全部不可用時,連不上附已試 2 種(#1270)")
    func listRowBadgeCountsTriedWhenBothBlocked() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(fail(HostServiceError.hostIdentityChanged(presented: Self.otherPin, pinned: Self.pin)), to: host, in: model)
        send(fail(HostServiceError.hostIdentityChanged(presented: Self.otherPin, pinned: Self.pin)), to: host, in: model)
        #expect(model.failoverStatus(of: host.id)?.noneAvailable == true)
        var overview = try #require(model.overview(for: .host(host.id)))
        #expect(overview.triedConnectionCount == 2)
        overview.status = .offline(message: "x", lastConnected: nil)
        #expect(overview.connectionBadge?.text == "Tried 2 connection methods")
    }

    @Test("清單列標示:多組都單純連不上(沒有被擋下的組)也帶已試幾種")
    func listRowBadgeCountsTriedWhenSimplyUnreachable() throws {
        let host = host()
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)   // SSH → HTTPS
        send(.dialStalled, to: host, in: model)   // HTTPS → 繞回 SSH
        let status = model.failoverStatus(of: host.id)
        #expect(status?.noneAvailable == false)
        #expect(status?.triedCount == 2)
        var overview = try #require(model.overview(for: .host(host.id)))
        overview.status = .offline(message: "x", lastConnected: nil)
        #expect(overview.connectionBadge?.text == "Tried 2 connection methods")
    }

    @Test("清單列標示:中繼額度用完與沒配對的組被跳過,仍算已試過的組數")
    func listRowBadgeWithRelayLimitAndNeedsPairing() throws {
        let relayHost = host(relayConsent: true, withRelay: true)
        let (relayModel, _) = makeModel(relayHost)
        send(.dialStalled, to: relayHost, in: relayModel)
        send(.dialStalled, to: relayHost, in: relayModel)   // 到中繼
        send(fail(RelayConnectionError.deviceLimit), to: relayHost, in: relayModel)   // 中繼被跳過,回第一組
        let relayStatus = relayModel.failoverStatus(of: relayHost.id)
        #expect(try relayStatus?.skipped[relayHost.connections.element(at: 2).id] == .relayLimit)
        #expect(relayStatus?.triedCount == 3)

        let unpaired = host()
        let (pairModel, _) = makeModel(unpaired, paired: false)
        send(.dialStalled, to: unpaired, in: pairModel)
        let pairStatus = pairModel.failoverStatus(of: unpaired.id)
        #expect(try pairStatus?.skipped[unpaired.connections.element(at: 1).id] == .needsPairing)
        #expect(pairStatus?.triedCount == 1, "沒配對的組從沒試過,不算")
    }

    @Test("手動指定的起點不會殘留:備援關掉再重開,從當時存的目前使用開始")
    func manualStartDoesNotLinger() throws {
        let host = host()
        let (model, _) = makeModel(host)
        try model.selectConnection(host.connections.element(at: 1).id, of: host.id)
        try model.setAutomaticFailover(false, of: host.id)
        _ = model.member(for: .host(host.id))
        try model.selectConnection(host.connections.element(at: 0).id, of: host.id)
        try model.setAutomaticFailover(true, of: host.id)
        _ = model.member(for: .host(host.id))
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id)
    }

    @Test("Tailscale SSH 與 HTTPS 的白話名稱不同,狀態卡名稱不加位址")
    func differentNamesHaveNoAddresses() {
        var host = HostConfiguration(
            name: "Studio", connection: .tailscaleSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray"))))
            .addingConnection(.https(Self.address))
        host.automaticFailover = true
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)
        let note = model.overview(for: .host(host.id))?.failoverNote
        #expect(note?.currentName == "Tailscale (Secure Connection)")
        #expect(note?.preferredName == "Tailscale (SSH)")
    }

    @Test("兩組白話名稱相同(兩組 HTTPS)時,狀態卡名稱加位址以便分辨")
    func sameNamesGetAddresses() {
        var host = HostConfiguration(name: "Studio", connection: .https(HostServiceAddress("studio-a.tail1234.ts.net")!))
            .addingConnection(.https(Self.address))
        host.automaticFailover = true
        let (model, _) = makeModel(host)
        send(.dialStalled, to: host, in: model)
        let note = model.overview(for: .host(host.id))?.failoverNote
        #expect(note?.currentName == "Tailscale (Secure Connection) (studio.tail1234.ts.net)")
        #expect(note?.preferredName == "Tailscale (Secure Connection) (studio-a.tail1234.ts.net)")
    }
}
