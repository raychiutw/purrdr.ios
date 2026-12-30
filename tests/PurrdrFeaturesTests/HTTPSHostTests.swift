import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Security
import Testing

/// 假的配對與撤銷 HTTPS 請求：配對碼 `K7QM-2XPA` 換得待核准的 `token-paired`、第一次查狀態就核准,`OLD0-CODE` 過期;記錄每個 POST 請求。
final class FakeHostServiceHTTP: HostServiceHTTPSending, @unchecked Sendable {
    struct Request: Equatable {
        var url: URL
        var bearerToken: String?
        var body: [String: String]?
    }

    private let lock = NSLock()
    private var recorded: [Request] = []
    let host = PairingHostSide()

    var requests: [Request] { lock.withLock { recorded } }
    var presentation = TLSPresentation.trusted
    var hostKey: TLSKeyFingerprint?
    private(set) var pairPins: [TLSKeyFingerprint?] = []

    func presentedTLS(of url: URL) async -> TLSPresentation { lock.withLock { presentation } }

    func post(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try lock.withLock {
            if url.path() == "/v1/pair" { pairPins.append(tlsPin) }
            if let hostKey, let tlsPin, hostKey != tlsPin { throw HostServiceError.tlsKeyChanged }
        }
        return try respond(url, bearerToken: bearerToken, body: body, tlsPin: tlsPin)
    }

    func get(_ url: URL, bearerToken: String?, tlsPin: TLSKeyFingerprint?) async throws -> HostServiceHTTPResponse {
        try await get(url, bearerToken: bearerToken)
    }
    var pairCount: Int { requests.count { $0.url.path() == "/v1/pair" } }

    func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        guard let response = host.respond(to: url, body: nil, deviceToken: "token-paired") else { throw HostServiceError.unexpectedResponse }
        return response
    }

    func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        try respond(url, bearerToken: bearerToken, body: body, tlsPin: nil)
    }

    private func respond(_ url: URL, bearerToken: String?, body: Data?, tlsPin: TLSKeyFingerprint?) throws -> HostServiceHTTPResponse {
        // 本文有布林欄位(`device_approval`,#904):只留字串欄位給既有的斷言。
        let fields = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?.compactMapValues { $0 as? String }
        lock.withLock { recorded.append(Request(url: url, bearerToken: bearerToken, body: fields)) }
        if url.path() == "/v1/revoke" { return HostServiceHTTPResponse(status: 204, body: Data()) }
        if url.path() == "/v1/pair/reveal" || fields?["pairing_code"] == "K7QM-2XPA",
            let response = host.respond(to: url, body: body, tlsPin: tlsPin, deviceToken: "token-paired") {
            return response
        }
        switch fields?["pairing_code"] {
        case "OLD0-CODE":
            return HostServiceHTTPResponse(
                status: 401, body: Data(#"{"type":"error","code":"pairing_code_expired","message":"pairing code expired"}"#.utf8))
        default:
            return HostServiceHTTPResponse(
                status: 401, body: Data(#"{"type":"error","code":"pairing_code_invalid","message":"unknown"}"#.utf8))
        }
    }
}

/// 記錄建立了哪些 HTTPS 主機連線(位址與當時讀到的權杖),給出回放 snapshot 的假主機連線。
@MainActor
final class HostServiceConnections {
    private(set) var addresses: [HostServiceAddress] = []
    private(set) var tokens: [String?] = []
    var connections: [any HostConnection] = []

    func access(tokens store: any DeviceTokenStore = InMemoryDeviceTokenStore(), http: FakeHostServiceHTTP = FakeHostServiceHTTP())
        -> HostServiceAccess {
        HostServiceAccess.ungated(tokens: store, pairing: HostServicePairing.untimed(http: http), deviceName: "Ray 的 iPhone") { address, token in
            self.addresses.append(address)
            self.tokens.append(try? token.peek())
            return self.connections.isEmpty ? FakeHostConnection() : self.connections.removeFirst()
        }
    }

    /// 讀得到錄製 snapshot 的記憶體主機服務連線(#776)。
    static func healthy() async -> any HostConnection {
        await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
    }
}

@MainActor
@Suite("新增 HTTPS 主機")
struct HTTPSHostEditorTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!

    static func fill(_ model: HostEditorModel, code: String = "K7QM-2XPA") {
        model.connectionMethod = .https
        model.name = "Studio"
        model.address = "studio.tail1234.ts.net"
        model.pairingCode = code
    }

    @Test("以配對碼換得裝置權杖，用它連上主機服務後才能儲存;權杖存在這支裝置，主機設定記 HTTPS 與位址")
    func pairsTestsAndSaves() async throws {
        let store = MemoryHostStore()
        let tokens = InMemoryDeviceTokenStore()
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let model = HostEditorModel(store: store, hostService: connections.access(tokens: tokens, http: http), makeChannel: ChannelFactory().make)
        Self.fill(model)

        await model.test()

        guard case .connected(let check) = model.phase else { Issue.record("沒有連上:\(model.phase)"); return }
        #expect(check.agentCount == 3)
        #expect(check.readOnly == false)
        #expect(http.requests.first?.url.absoluteString == "https://studio.tail1234.ts.net/v1/pair")
        let commitment = try #require(http.host.commitment)
        #expect(http.requests.first?.body == ["pairing_code": "K7QM-2XPA", "device_name": "Ray 的 iPhone", "commitment": commitment])
        #expect(connections.addresses == [Self.address])
        #expect(connections.tokens == ["token-paired"])
        #expect(model.canSave)

        let saved = try #require(model.save())
        #expect(saved.connectionMethod == .https)
        #expect(saved.hostService == Self.address)
        #expect(store.hosts == [saved])
        #expect(try tokens.deviceToken(for: saved.id) == "token-paired")
    }

    @Test("配對碼只能用一次：再測一次沿用剛拿到的權杖，不再送配對")
    func pairingCodeUsedOnce() async throws {
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy(), await HostServiceConnections.healthy()]
        let model = HostEditorModel(store: MemoryHostStore(), hostService: connections.access(http: http), makeChannel: ChannelFactory().make)
        Self.fill(model)

        await model.test()
        await model.test()

        #expect(http.pairCount == 1)
        #expect(connections.tokens == ["token-paired", "token-paired"])
    }

    @Test(
        "配對碼過期或不對：說明原因，不能儲存",
        arguments: [("OLD0-CODE", HostServiceError.pairingCodeExpired), ("ZZZZ-ZZZZ", .pairingCodeInvalid)])
    func pairingFails(code: String, expected: HostServiceError) async throws {
        let model = HostEditorModel(store: MemoryHostStore(), hostService: HostServiceConnections().access(), makeChannel: ChannelFactory().make)
        Self.fill(model, code: code)

        await model.test()

        #expect(model.phase == .failed(DisplayedError(error: expected, connection: .https)))
        #expect(!model.canSave)
    }

    @Test("編輯已配對的 HTTPS 主機、沒輸入新的配對碼：用存著的權杖測試，不送配對")
    func editingUsesStoredToken() async throws {
        let existing = HostConfiguration(name: "Studio", hostService: Self.address)
        let tokens = InMemoryDeviceTokenStore(tokens: [existing.id: "token-saved"])
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let model = HostEditorModel(
            store: MemoryHostStore(), editing: existing, hostService: connections.access(tokens: tokens, http: http),
            makeChannel: ChannelFactory().make)
        #expect(model.connectionMethod == .https)
        #expect(model.address == "studio.tail1234.ts.net")

        model.name = "Studio Mac"
        await model.test()
        let saved = try #require(model.save())

        #expect(http.requests.isEmpty)
        #expect(connections.tokens == ["token-saved"])
        #expect(saved.id == existing.id)
        #expect(try tokens.deviceToken(for: existing.id) == "token-saved")
    }

    @Test("新的 HTTPS 主機沒有配對碼不能測試;位址不是 https 也不能")
    func needsCodeAndAddress() {
        let model = HostEditorModel(store: MemoryHostStore(), hostService: HostServiceConnections().access(), makeChannel: ChannelFactory().make)
        Self.fill(model, code: "")
        #expect(!model.canTest)

        model.pairingCode = "K7QM-2XPA"
        model.address = "http://studio.tail1234.ts.net"
        #expect(!model.canTest)

        model.address = "studio.tail1234.ts.net"
        #expect(model.canTest)
    }

    @Test("配對碼小寫鍵入(硬體鍵盤、貼上)也以大寫配對(#236)")
    func lowercasePairingCodePairsUppercased() async {
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let model = HostEditorModel(store: MemoryHostStore(), hostService: connections.access(http: http), makeChannel: ChannelFactory().make)
        Self.fill(model, code: "k7qm-2xpa")

        await model.test()

        #expect(http.requests.first?.body?["pairing_code"] == "K7QM-2XPA")
    }

    @Test("QR code 的配對連結帶入 HTTPS、位址與配對碼")
    func importsPairingLink() throws {
        let model = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        let url = try #require(URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net&code=K7QM-2XPA"))

        let editor = try model.screens.makeImportEditor(url)

        #expect(editor.connectionMethod == .https)
        #expect(editor.address == "studio.tail1234.ts.net")
        #expect(editor.pairingCode == "K7QM-2XPA")
        #expect(editor.name == "studio")
    }


    @Test("編輯沒有權杖的 HTTPS 主機(同步來的):要輸入配對碼才能測試，配對後存下權杖")
    func pairsSyncedHost() async throws {
        let synced = HostConfiguration(name: "Studio", hostService: Self.address)
        let tokens = InMemoryDeviceTokenStore()
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let model = HostEditorModel(
            store: MemoryHostStore(), editing: synced, hostService: connections.access(tokens: tokens, http: http),
            makeChannel: ChannelFactory().make)

        #expect(model.needsPairingCode)
        #expect(!model.canTest)
        model.pairingCode = "K7QM-2XPA"
        await model.test()
        let saved = try #require(model.save())

        #expect(saved.id == synced.id)
        #expect(try tokens.deviceToken(for: synced.id) == "token-paired")
    }

    @Test("herdr 低於 0.9.5:與 SSH 一樣顯示需要更新，不能儲存")
    func outdatedHerdrNeedsUpdate() async throws {
        let snapshot = String(decoding: Fixtures.data("session.snapshot.ndjson"), as: UTF8.self)
            .replacingOccurrences(of: #""version":"0.9.5""#, with: #""version":"0.9.4""#)
        let outdated = await InMemoryHostService.serving(recordedSnapshots: [Data(snapshot.utf8)]).connection()
        let connections = HostServiceConnections()
        connections.connections = [outdated]
        let model = HostEditorModel(store: MemoryHostStore(), hostService: connections.access(), makeChannel: ChannelFactory().make)
        Self.fill(model)

        await model.test()

        #expect(model.phase == .needsUpdate(HerdrVersion(major: 0, minor: 9, patch: 4)))
        #expect(!model.canSave)
    }

    @Test("herdr 太舊而主機能代為更新:編輯頁與引導拿得到更新內容;沒有這項能力維持原本說明", arguments: [
        (["herdr_update"], true), ([], false),
    ] as [([String], Bool)])
    func outdatedHerdrOffersHostUpdate(features: [String], offered: Bool) async throws {
        let service = InMemoryHostService(herdrVersion: "0.9.4", features: features) { message in
            guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.agentsListResult(.init(requestId: request.requestId, snapshot: HostSnapshot(version: "0.9.4", workspaces: [], agents: [])))]
        }
        let connections = HostServiceConnections()
        connections.connections = [service.connection()]
        let model = HostEditorModel(store: MemoryHostStore(), hostService: connections.access(), makeChannel: ChannelFactory().make)
        Self.fill(model)

        await model.test()

        #expect(model.phase == .needsUpdate(HerdrVersion(major: 0, minor: 9, patch: 4)))
        #expect((model.herdrUpdate != nil) == offered)

        // 改成別台主機後,不能再按到剛才那台的更新;改回來才又看得到。
        let tested = model.address
        model.address = "other.tail1234.ts.net"
        #expect(model.herdrUpdate == nil)
        model.address = tested
        #expect((model.herdrUpdate != nil) == offered)
    }

    @Test("更新 herdr 用的連線:離開編輯畫面後就關閉,不再重撥")
    func leavingTheEditorClosesTheHerdrUpdateConnection() async throws {
        let service = InMemoryHostService(herdrVersion: "0.9.4", features: ["herdr_update"]) { message in
            guard case .agentsList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.agentsListResult(.init(requestId: request.requestId, snapshot: HostSnapshot(version: "0.9.4", workspaces: [], agents: [])))]
        }
        let connection = service.connection()
        let connections = HostServiceConnections()
        connections.connections = [connection]
        var model: HostEditorModel? = HostEditorModel(store: MemoryHostStore(), hostService: connections.access(), makeChannel: ChannelFactory().make)
        Self.fill(try #require(model))
        await model?.test()
        #expect(await connection.hostAdvertises(.herdrUpdate) == true, "前提:測試後還能重撥")

        model = nil

        try await waitUntil { await connection.hostAdvertises(.herdrUpdate) != true }
    }

    @Test("配對成功但沒儲存就取消：請主機撤銷剛拿到的權杖，主機不留沒用的權杖")
    func cancellingAfterPairingRevokesToken() async throws {
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let model = HostEditorModel(store: MemoryHostStore(), hostService: connections.access(http: http), makeChannel: ChannelFactory().make)
        Self.fill(model)
        await model.test()

        model.discardUnsavedPairing()

        try await waitUntil { http.requests.last?.url.path() == "/v1/revoke" }
        #expect(http.requests.last == .init(url: Self.address.revokeURL, bearerToken: "token-paired", body: nil))
    }

    @Test("改了位址再配對一次：前一台主機拿到、沒用到的權杖請它撤銷")
    func pairingAgainRevokesPreviousToken() async throws {
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy(), await HostServiceConnections.healthy()]
        let model = HostEditorModel(store: MemoryHostStore(), hostService: connections.access(http: http), makeChannel: ChannelFactory().make)
        Self.fill(model)
        await model.test()

        model.address = "box.tail1234.ts.net"
        await model.test()

        let revokeURL = Self.address.revokeURL
        try await waitUntil { http.requests.contains { $0.url == revokeURL } }
        #expect(http.requests.filter { $0.url == revokeURL }.map(\.bearerToken) == ["token-paired"])
    }

    @Test("配對後儲存：權杖在用，取消或離開編輯器都不撤銷")
    func savedPairingIsKept() async throws {
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        // 撤銷都經執行器:手動執行器收不到工作就是沒有撤銷。
        let executor = ManualRetirementExecutor()
        let model = HostEditorModel(
            store: MemoryHostStore(), hostService: connections.access(http: http), retirementExecutor: executor,
            makeChannel: ChannelFactory().make)
        Self.fill(model)
        await model.test()
        _ = try #require(model.save())

        model.discardUnsavedPairing()

        #expect(executor.runningIDs.isEmpty)
        let revokeURL = Self.address.revokeURL
        #expect(http.requests.allSatisfy { $0.url != revokeURL })
    }

    @Test("編輯已配對的 HTTPS 主機不必輸入配對碼")
    func pairedHostNeedsNoCode() {
        let existing = HostConfiguration(name: "Studio", hostService: Self.address)
        let model = HostEditorModel(
            store: MemoryHostStore(), editing: existing,
            hostService: HostServiceConnections().access(tokens: InMemoryDeviceTokenStore(tokens: [existing.id: "token-saved"])),
            makeChannel: ChannelFactory().make)

        #expect(!model.needsPairingCode)
        #expect(model.canTest)
    }
}

@MainActor
@Suite("HTTPS 主機")
struct HTTPSHostsModelTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!

    @Test("HTTPS 主機的 Agent 列表經主機服務讀取，帶這支裝置存的權杖;主機清單顯示位址")
    func agentListOverHTTPS() async throws {
        let host = HostConfiguration(name: "Studio", hostService: Self.address)
        let store = MemoryHostStore()
        store.hosts = [host]
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let channels = ChannelFactory()
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: connections.access(tokens: InMemoryDeviceTokenStore(tokens: [host.id: "token-saved"])),
            makeChannel: channels.make)

        model.load()
        await model.agentList.load()

        #expect(connections.addresses == [Self.address])
        #expect(connections.tokens == ["token-saved"])
        #expect(channels.endpoints.isEmpty, "HTTPS 主機不應該開 SSH 連線")
        #expect(model.agentList.sections.flatMap(\.rows).count == 3)
        #expect(model.rows.first?.subtitle == "https://studio.tail1234.ts.net")
    }

    @Test("主機清單：沒有裝置權杖的 HTTPS 主機標示要配對;已配對的與 SSH 主機不標示")
    func rowsShowUnpairedHosts() {
        let unpaired = HostConfiguration(name: "Synced", hostService: Self.address)
        let paired = HostConfiguration(name: "Paired", hostService: HostServiceAddress("box.tail1234.ts.net")!)
        let ssh = HostConfiguration(name: "SSH", endpoint: SSHEndpoint(host: "studio-mac", username: "ray"))
        let store = MemoryHostStore()
        store.hosts = [unpaired, paired, ssh]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: HostServiceConnections().access(tokens: InMemoryDeviceTokenStore(tokens: [paired.id: "token-saved"])),
            makeChannel: ChannelFactory().make)

        model.load()

        let needsPairing = Dictionary(uniqueKeysWithValues: model.rows.map { ($0.title, $0.needsPairing) })
        #expect(needsPairing == ["Synced": true, "Paired": false, "SSH": false])
    }

    @Test("沒有記錄的選取中主機時，預設跳過還沒配對的 HTTPS 主機(連不上)")
    func defaultSelectionSkipsUnpairedHost() {
        let unpaired = HostConfiguration(name: "Alpha HTTPS", hostService: Self.address)
        let ssh = HostConfiguration(name: "Beta Mac", endpoint: SSHEndpoint(host: "beta-mac", username: "ray"))
        let store = MemoryHostStore()
        store.hosts = [unpaired, ssh]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: HostServiceConnections().access(tokens: InMemoryDeviceTokenStore()),
            makeChannel: ChannelFactory().make)

        model.load()

        #expect(model.selection == .host(ssh.id))
    }

    @Test("已存主機都還沒配對時，預設仍是第一台(點了去配對)")
    func defaultSelectionFallsBackToUnpairedHost() {
        let unpaired = HostConfiguration(name: "Alpha HTTPS", hostService: Self.address)
        let store = MemoryHostStore()
        store.hosts = [unpaired]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(),
            hostService: HostServiceConnections().access(tokens: InMemoryDeviceTokenStore()),
            makeChannel: ChannelFactory().make)

        model.load()

        #expect(model.selection == .host(unpaired.id))
    }

    @Test("配對完儲存後，主機清單不再標示要配對")
    func pairingClearsUnpairedRow() async throws {
        let synced = HostConfiguration(name: "Studio", hostService: Self.address)
        let store = MemoryHostStore()
        store.hosts = [synced]
        let tokens = InMemoryDeviceTokenStore()
        let connections = HostServiceConnections()
        // 第一條給列表上那台主機的連線，第二條給編輯器的連線測試。
        connections.connections = [await HostServiceConnections.healthy(), await HostServiceConnections.healthy()]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: connections.access(tokens: tokens), makeChannel: ChannelFactory().make)
        model.load()
        #expect(model.rows.first?.needsPairing == true)

        let editor = model.screens.makeEditor(editing: synced)
        editor.pairingCode = "K7QM-2XPA"
        await editor.test()
        let saved = try #require(editor.save())
        model.didSave(saved)

        #expect(model.rows.first?.needsPairing == false)
    }

    @Test("刪除 HTTPS 主機：請主機服務撤銷這支裝置的權杖，並刪掉這支裝置存的權杖")
    func deleteRevokesToken() async throws {
        let host = HostConfiguration(name: "Studio", hostService: Self.address)
        let store = MemoryHostStore()
        store.hosts = [host]
        let tokens = InMemoryDeviceTokenStore(tokens: [host.id: "token-saved"])
        let http = FakeHostServiceHTTP()
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: HostServiceConnections().access(tokens: tokens, http: http),
            makeChannel: ChannelFactory().make)
        model.load()

        try await model.delete(host.id)

        #expect(try tokens.deviceToken(for: host.id) == nil)
        #expect(store.hosts.isEmpty)
        try await waitUntil { !http.requests.isEmpty }
        #expect(http.requests == [.init(url: Self.address.revokeURL, bearerToken: "token-saved", body: nil)])
    }

    @Test("深層連結 purrdr://pair 選設定 tab,帶著要配對的連結")
    func pairingLinkOpensHosts() throws {
        let navigation = TopNavigationModel()
        let link = try #require(URL(string: "purrdr://pair?address=studio.tail1234.ts.net&code=K7QM-2XPA"))

        #expect(navigation.open(link))
        #expect(navigation.tab == .settings)
        #expect(navigation.pendingHostImport == link)
    }
}

@MainActor
@Suite("HTTPS 主機的權杖失效")
struct HTTPSDeviceTokenRejectionTests {
    /// 每個請求都以權杖被撤銷失敗，並計數(列表只會讀快照與訂閱事件)。
    actor RevokedConnection: ForwardingHostConnection {
        let base: any HostConnection = FailingHostConnection(error: HostServiceError.deviceTokenRevoked)
        private(set) var attempts = 0

        func readSnapshot() async throws -> HostSnapshot {
            attempts += 1
            throw HostServiceError.deviceTokenRevoked
        }

        func subscribeToEvents(_ subscriptions: [EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error> {
            attempts += 1
            throw HostServiceError.deviceTokenRevoked
        }
    }

    @Test("權杖被撤銷：列表說明要重新配對，即時更新停下來等使用者，不會一直重連")
    func revokedTokenStopsLiveUpdates() async throws {
        let connection = RevokedConnection()
        let model = AgentListModel(client: HerdrClient(connection: connection), sleep: { _ in })

        let run = Task { await model.run() }
        try await waitUntil { model.isWaitingForRetry }
        await mainActorSentinel()

        #expect(await connection.attempts == 1)
        #expect(model.phase == .failed(HostErrorText.message(for: HostServiceError.deviceTokenRevoked)))
        run.cancel()
    }

    @Test("權杖失效的說明引導重新配對")
    func messagesGuideToPairAgain() {
        for error in [HostServiceError.deviceTokenRevoked, .deviceTokenInvalid, .notPaired] {
            #expect(HostErrorText.message(for: error).contains("connect again"), "\(error)")
        }
    }

    @Test("這支裝置不在 tailnet 時請使用者開 Tailscale;主機離線時請使用者確認主機醒著")
    func notOnTailnetAndHostOfflineReadDifferently() {
        let notOnTailnet = HostErrorText.message(for: HostServiceError.notOnTailnet)
        let hostOffline = HostErrorText.message(for: HostServiceError.unreachable)

        #expect(notOnTailnet == String(localized: "Tailscale is off on this device. Turn it on, then try again."))
        #expect(hostOffline == String(localized: "The host didn’t answer. Make sure it’s awake. If you use Tailscale, make sure it’s on for both devices."))
    }

    @Test("協定版本不相容：說明要更新的是主機服務還是 Purrdr;herdr 太舊時說明更新 herdr")
    func updateMessagesNameWhatToUpdate() {
        let olderHostService = HostErrorText.message(for: HostServiceError.protocolVersionUnsupported(supported: [HostServiceProtocol.version - 1]))
        let newerHostService = HostErrorText.message(for: HostServiceError.protocolVersionUnsupported(supported: [HostServiceProtocol.version + 1]))
        let olderHerdr = HostErrorText.message(for: HostServiceError.herdrCapabilityMissing)

        #expect(olderHostService == String(localized: "The Purrdr host service on this host is older than this version of Purrdr. Update the host service on the host."))
        #expect(newerHostService == String(localized: "The Purrdr host service on this host is newer than this version of Purrdr. Update Purrdr."))
        #expect(olderHerdr.contains("Update herdr"))
    }

    @Test("主機服務版本不足：請使用者更新主機服務，而不是說不支援")
    func outdatedHostServiceAsksForUpdate() {
        let message = HostErrorText.message(for: HostServiceError.hostServiceUpdateRequired(.fileFetch, installedVersion: "0.3.0"))

        #expect(message == String(localized: "This needs a newer Purrdr host service (this host has 0.3.0). In Settings > Hosts, open this host to update the host service."))
        #expect(message != HostErrorText.message(for: HostServiceError.unsupported("file.stat")))
    }

    @Test("主機服務沒回報版本時，更新說明不提版本")
    func outdatedHostServiceWithoutVersion() {
        let message = HostErrorText.message(for: HostServiceError.hostServiceUpdateRequired(.fileFetch, installedVersion: nil))

        #expect(message == String(localized: "This needs a newer Purrdr host service. In Settings > Hosts, open this host to update the host service."))
    }
}

@Suite("裝置權杖存 Keychain")
struct DeviceTokenKeychainTests {
    @Test("權杖存成「解鎖時、僅此裝置」且不同步的項目;讀得回來，設成 nil 就刪除")
    func storedOnlyOnThisDevice() throws {
        let keychain = FakeKeychain()
        let store = KeychainDeviceTokenStore(keychain: keychain)
        let host = UUID()

        try store.setDeviceToken("token-paired", for: host)

        let attributes = try #require(keychain.addedAttributes.first)
        #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect(attributes[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(attributes[kSecAttrService as String] as? String == "com.raychiu.purrdr.device-token")
        #expect(try store.deviceToken(for: host) == "token-paired")
        try store.setDeviceToken(nil, for: host)
        #expect(try store.deviceToken(for: host) == nil)
    }
}
