import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

@MainActor
@Suite("主機清單")
struct HostsModelTests {
    static let pin = HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww")!
    static let studio = HostConfiguration(
        name: "Studio", endpoint: SSHEndpoint(host: "studio-mac", username: "demo"),
        herdr: HerdrInstallation(session: "work"), operatingSystem: .macOS, hostKeyPin: pin)

    @Test("Demo 模式中選 Demo 主機，Agent 列表讀 Demo 的資料")
    func noHostsUsesDemo() async {
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let model = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), demoHostService: service, makeChannel: ChannelFactory().make)

        model.load()
        model.enterDemoMode()
        await model.agentList.load()

        #expect(model.selection == .demo)
        #expect(model.agentList.list(for: model.selection)?.phase == .loaded)
    }

    @Test("有已存的主機時，Agent 列表經那台主機的主機服務(SSH 橋接,#754)讀;通道帶 pin")
    func savedHostDrivesAgentList() async throws {
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let real = FakeHost()
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let factory = ChannelFactory(real)
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: BridgesByAddress(["studio-mac": service.connection()]).access(),
            makeChannel: factory.make)

        model.load()
        await model.agentList.load()

        #expect(model.selection == .host(Self.studio.id))
        #expect(factory.endpoints == [Self.studio].compactMap(\.ssh?.endpoint))
        #expect(factory.pins == [Self.pin])
        #expect(model.agentList.sections.flatMap(\.rows).count == 3)
        #expect(service.requests(of: "agents.list").count == 1)
        #expect(await real.executions.isEmpty, "列表不再經通道送 herdr 指令")
    }

    @Test("冷啟動的背景載入:載入前 isLoaded 為 false(畫面顯示進度指示),讀完才套用主機並選取(#590)")
    func backgroundLoadAppliesHostsAndMarksLoaded() async {
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        #expect(!model.isLoaded)
        #expect(model.hosts.isEmpty)

        await model.loadInBackground()

        #expect(model.isLoaded)
        #expect(model.hosts == [Self.studio])
        #expect(model.selection == .host(Self.studio.id))
    }

    @Test("Windows 主機(連線測試偵測到的 OS):Agent 列表經主機服務讀(#754),不再對通道送 herdr 的 PowerShell 指令")
    func windowsHostListsViaHostService() async throws {
        var pc = Self.studio
        pc.operatingSystem = .windows
        let store = MemoryHostStore()
        store.hosts = [pc]
        let real = FakeHost()
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: BridgesByAddress(["studio-mac": service.connection()]).access(),
            makeChannel: ChannelFactory(real).make)

        model.load()
        await model.agentList.load()

        #expect(model.agentList.sections.flatMap(\.rows).count == 3)
        #expect(await real.executions.isEmpty)
    }

    @Test("作業系統未知的主機(主機同步帶來的新主機):通道的第一個指令(橋接)之前先偵測，偵測到 Windows 就記住 OS(#26)")
    func unknownOperatingSystemIsDetectedBeforeCommands() async throws {
        var synced = Self.studio
        synced.operatingSystem = nil
        let store = MemoryHostStore()
        store.hosts = [synced]
        let real = FakeHost()
        await real.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("MINGW64_NT-10.0-19045\n".utf8)))
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory(real).make)

        model.load()
        await model.agentList.load()

        #expect(await real.unmetExpectations.isEmpty)
        #expect(store.hosts.first?.operatingSystem == .windows, "偵測結果存起來，下次不必再偵測")
        #expect(model.hosts.first?.operatingSystem == .windows)
    }

    @Test("偵測到的作業系統存不進這支裝置：留下診斷紀錄，這次執行仍用偵測結果")
    func detectedOperatingSystemSaveFailureIsLogged() async throws {
        var synced = Self.studio
        synced.operatingSystem = nil
        let store = MemoryHostStore()
        store.hosts = [synced]
        let real = FakeHost()
        await real.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Linux\n".utf8)))
        let log = RecordingDiagnosticLog()
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), diagnostics: log.log, makeChannel: ChannelFactory(real).make)
        model.load()
        store.saveError = SaveFailed()

        await model.agentList.load()

        #expect(model.hosts.first?.operatingSystem == .linux)
        #expect(store.hosts.first?.operatingSystem == nil)
        #expect(log.messages.count == 1)
        #expect(log.messages.first?.contains("operating system") == true, "\(log.messages)")
    }

    @Test("作業系統未知、偵測到 macOS／Linux:記住 OS,之後照常送 POSIX 指令(#26)")
    func unknownOperatingSystemDetectsPosix() async throws {
        var synced = Self.studio
        synced.operatingSystem = nil
        let store = MemoryHostStore()
        store.hosts = [synced]
        let real = FakeHost()
        await real.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Linux\n".utf8)))
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory(real).make)

        model.load()
        await model.agentList.load()

        #expect(await real.unmetExpectations.isEmpty)
        #expect(store.hosts.first?.operatingSystem == .linux)
    }

    /// 檔案頁的清單經 SSH 橋接的主機服務(`directory.list`,#783):家目錄 `/Users/demo` 底下什麼都沒有。
    static func listingAccess() -> HostServiceAccess {
        let service = InMemoryHostService { message in
            guard case .directoryList(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.directoryListResult(.init(
                requestId: request.requestId, path: request.path, directories: [], truncated: false,
                entries: request.includeFiles == true ? [] : nil))]
        }
        return HostServiceAccess.ungated(makeBridgeConnection: { _, _ in service.connection() })
    }

    @Test("登入 Shell 與檔案瀏覽開在選取中主機上，標題／副標是主機名稱")
    func loginShellAndFilesUseSelectedHost() async throws {
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let real = FakeHost()
        await real.expectPTY(PTYRequest(columns: 80, rows: 24))
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostService: Self.listingAccess(), makeChannel: ChannelFactory(real).make)
        model.load()

        let shell = model.member(for: model.selection).loginShell()
        shell.viewDidResize(columns: 80, rows: 24)
        let files = model.member(for: model.selection).folderBrowser()
        await files.load()
        #expect(try await real.waitForPTYs(1) == 1)

        #expect(shell.title == "Studio")
        #expect(files.hostName == "Studio")
        // 清單走 `files.*`(#1137),記憶體主機服務不回應原始的 `files.*`,所以這裡不斷言起點路徑;起點由 `HostFilesFolderListingTests` 守。
        #expect(await real.unmetExpectations.isEmpty)
    }

    @Test("檔案瀏覽上傳文字檔時以 gzip 傳輸(系統 DEFLATE),經主機服務的 folder.upload.*,通道上不執行任何指令")
    func filesUploadUsesGzipThroughHostService() async throws {
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let real = FakeHost()
        let log = Data(String(repeating: "purrdr upload log line\n", count: 200).utf8)
        let transfer = UploadTransfer.prepare(log, named: "build.log", deflate: SystemDeflate())
        let service = InMemoryHostService(features: ["folder_upload"]) { message in
            switch message {
            case .directoryList(let request):
                return [.directoryListResult(.init(
                    requestId: request.requestId, path: request.path, directories: [], truncated: false,
                    entries: request.includeFiles == true ? [] : nil))]
            case .folderUploadStart(let start):
                return [.folderUploadStartResult(.init(requestId: start.requestId, uploadId: "u1"))]
            case .folderUploadChunk(let chunk):
                return [.folderUploadChunkResult(.init(
                    requestId: chunk.requestId, uploadId: "u1", received: transfer.payload.count, path: "/Users/demo/build.log", renamed: false))]
            default: return InMemoryHostService.rejectsUnhandled(message)
            }
        }
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: HostServiceAccess.ungated(makeBridgeConnection: { _, _ in service.connection() }),
            makeChannel: ChannelFactory(real).make)
        model.load()

        // 清單走 `files.*`(#1137):直接站在家目錄這一層上傳,上傳本身仍經 `folder.upload.*`。
        let files = model.member(for: model.selection).folderBrowser().child(at: "/Users/demo")
        await files.upload(log, named: "build.log")

        #expect(transfer.encoding == .gzip)
        let starts = service.requests(of: "folder.upload.start")
        guard case .folderUploadStart(let start)? = starts.first else {
            Issue.record("沒有送出 folder.upload.start")
            return
        }
        #expect(start.encoding == .gzip && start.size == log.count && start.transferSize == transfer.payload.count)
        #expect(start.folder == "/Users/demo" && start.name == "build.log")
        #expect(await real.executions.isEmpty)
    }

    @Test("新增對話開在選取中主機(帶 herdr session);開始後重讀列表並開那個 pane 的聊天")
    func newChatUsesSelectedHostAndOpensChat() async throws {
        let store = MemoryHostStore()
        store.hosts = [Self.studio]
        let real = FakeHost()
        // 建立 workspace、啟動 agent、資料夾解析與送出都經主機服務(#783):SSH 通道上沒有任何 herdr 或資料夾指令。
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]) { message in
            switch message {
            case .workspaceCreate(let request):
                [.workspaceCreateResult(.init(requestId: request.requestId, workspaceId: "w4", rootPaneId: "w4:p1"))]
            case .agentStart(let request): [.agentStartResult(.init(requestId: request.requestId, launchPending: false))]
            case .agentPrompt(let request): [.agentPromptResult(.init(requestId: request.requestId, delivery: "submitted"))]
            default: InMemoryHostService.rejectsUnhandled(message)
            }
        }
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), hostService: BridgesByAddress(["studio-mac": service.connection()]).access(),
            makeChannel: ChannelFactory(real).make)
        model.load()

        let newChat = model.member(for: model.selection).newChat()
        newChat.folder = "~/ledger"
        newChat.message = "Fix the CSV quoting"
        let started = await newChat.start()
        let workspace = try #require(started, "failure: \(String(describing: newChat.failure?.text))")
        let chat = await model.startedChat(workspace, on: model.selection)

        #expect(chat == ChatRoute(host: .host(Self.studio.id), paneID: "w4:p1"))
        #expect(model.agentList.list(for: .host(Self.studio.id))?.phase == .loaded)
        #expect(await real.unmetExpectations.isEmpty)
        #expect(service.requests(of: "agent.prompt").count == 1)
        #expect(!service.requests(of: "agents.list").isEmpty)
    }

    @Test("主機清單依名稱排序，每列顯示名稱、user@host:port,設了具名 session 就附註(#37 故事 24)")
    func rowsShowEndpointAndSession() {
        let store = MemoryHostStore()
        var plain = Self.studio.editingSSH {
            $0.endpoint = SSHEndpoint(host: "100.64.0.9", port: 2222, username: "ops")
            $0.herdr = HerdrInstallation()
        }
        plain.id = UUID()
        plain.name = "Linux box"
        store.hosts = [Self.studio, plain]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)

        model.load()

        #expect(model.rows == [
            HostRow(id: plain.id, title: "Linux box", subtitle: "ops@100.64.0.9:2222", session: nil, isSelected: true),
            HostRow(id: Self.studio.id, title: "Studio", subtitle: "demo@studio-mac:22", session: "work", isSelected: false),
        ])
    }

    @Test("新增主機儲存後出現在清單並成為選取中主機，列表改讀那台")
    func savedHostBecomesSelected() async {
        let store = MemoryHostStore()
        let real = FakeHost()
        let factory = ChannelFactory(real)
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: factory.make)
        model.load()

        store.hosts = [Self.studio]
        model.didSave(Self.studio)

        #expect(model.selection == .host(Self.studio.id))
        #expect(model.rows.map(\.id) == [Self.studio.id])
        #expect(factory.pins == [Self.pin])
    }

    @Test("Demo 也演出多主機(#34):沒有已存主機時，列表合併 Demo 與示範主機(含一台連不上);主機清單沒有它們;新增主機後消失")
    func demoShowsCompanionHosts() async throws {
        let store = MemoryHostStore()
        let snapshot = Fixtures.data("session.snapshot.ndjson")
        let demoService = await InMemoryHostService.serving(recordedSnapshots: [snapshot])
        let studioService = await InMemoryHostService.serving(recordedSnapshots: [snapshot])
        let buildBox = FakeHost()
        await buildBox.failConnection(with: SSHConnectionError.timedOut)
        let companions = [
            DemoCompanionHost(id: UUID(), name: "Studio Mac", icon: .macMini, channel: FakeHost(), hostService: studioService),
            DemoCompanionHost(id: UUID(), name: "Build Box", icon: .rack, channel: buildBox, hostService: InMemoryHostService.unreachable()),
        ]
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), demoCompanions: companions, demoHostService: demoService, makeChannel: ChannelFactory().make)

        model.load()
        model.enterDemoMode()
        await model.agentList.load()

        #expect(model.selection == .demo)
        #expect(model.agentList.sources.map(\.name) == ["Demo", "Studio Mac", "Build Box"])
        #expect(model.agentList.sections.flatMap(\.rows).count == 6)
        #expect(model.agentList.failures.map(\.name) == ["Build Box"])
        #expect(model.rows.isEmpty, "示範主機不是已存主機，不出現在主機清單")
        let window = try PaneWindow(kind: .chat, host: .host(companions.element(at: 0).id), paneID: "w1:p1", sessionID: nil, title: "ledger")
        #expect(window.route(hostIDs: model.listedHostIDs) != nil, "示範主機的聊天在新視窗開不起來")

        // 結束 Demo 模式後新增主機:範例主機與示範主機都收起來。
        model.exitDemoMode()
        store.hosts = [Self.studio]
        model.didSave(Self.studio)
        #expect(model.agentList.sources.map(\.name) == ["Studio"])
    }

    struct FailureCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var host: HostConfiguration
        var error: SSHConnectionError
        var text: String
    }

    nonisolated static let failureCases: [FailureCase] = {
        let settings = HostConfiguration.SSHSettings(
            endpoint: SSHEndpoint(host: "studio", username: "ray"), hostKeyPin: HostKeyFingerprint(stored: "SHA256:studio"))
        let tailscale = HostConfiguration(name: "Studio", connection: .tailscaleSSH(settings), operatingSystem: .macOS)
        let password = HostConfiguration(name: "Studio", connection: .openSSH(settings, authentication: .password), operatingSystem: .macOS)
        return [
            .init(testDescription: "Tailscale SSH 逾時:請人開 Tailscale", host: tailscale, error: .timedOut,
                  text: "The host didn’t answer in time. Make sure it’s awake and Tailscale is on for both devices."),
            .init(testDescription: "Tailscale SSH 拒絕連線:請人開 Tailscale", host: tailscale, error: .connectionRefused,
                  text: "The host refused the connection. Check that Tailscale is on, on the host."),
            .init(testDescription: "一般 SSH 逾時:不提 Tailscale", host: password, error: .timedOut,
                  text: "The host didn’t answer in time. Make sure it’s awake and this device is on a network that can reach it."),
            .init(testDescription: "一般 SSH 拒絕連線:請人開遠端登入", host: password, error: .connectionRefused,
                  text: "The host refused the connection. Check that Remote Login is on."),
            .init(testDescription: "密碼登入失敗:不說成金鑰", host: password, error: .authenticationFailed,
                  text: "The host didn’t accept this account name and password."),
        ]
    }()

    @Test("連不上選取中主機時,列表依連線方式說明原因(白話),不是泛用的讀取失敗", arguments: failureCases)
    func connectionFailureExplainedInAgentList(_ row: FailureCase) async {
        let store = MemoryHostStore()
        store.hosts = [row.host]
        let refused = FakeHost()
        await refused.failConnection(with: row.error)
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory(refused).make)

        model.load()
        await model.agentList.load()

        #expect(model.agentList.list(for: model.selection)?.phase == .failed(row.text))
    }

    static let httpsStudio = HostConfiguration(
        id: UUID(uuidString: "1D2E3F40-5A6B-4C7D-8E9F-0A1B2C3D4E5F")!, name: "Studio HTTPS",
        hostService: HostServiceAddress("studio.tail1234.ts.net")!)

    @Test("同步後需要重新確認的主機：所有主機選單的選項都標出來，沒被標記的不標(#572)")
    func hostOptionsFlagHostsNeedingReconfirmation() {
        var flagged = Self.httpsStudio
        flagged = flagged.settingNeedsReconfirmation(true, for: flagged.currentConnectionID)
        let store = MemoryHostStore()
        store.hosts = [Self.studio, flagged]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()

        let flags = { (options: [HostOption]) in options.map { [$0.id: $0.needsReconfirmation] } }
        let expected = [[HostSelection.host(Self.studio.id): false], [.host(flagged.id): true]]
        #expect(flags(model.screens.selectedHostPicker().options) == expected)
        #expect(flags(model.screens.newChatHostPicker().options) == expected)
        #expect(flags(model.screens.planUsage().hosts) == expected)
        #expect(flags(model.screens.dataUsage().hosts) == expected)
        #expect(model.agentList.hostFilterOptions.filter(\.needsReconfirmation).map(\.id) == [.host(flagged.id)])
    }

    @Test("方案用量畫面：主機選單列出所有已存主機(Demo 模式外不列範例主機)，預設選取中主機，記住上次選擇")
    func planUsageListsAllHosts() {
        let store = MemoryHostStore()
        store.hosts = [Self.studio, Self.httpsStudio]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()

        let usage = model.screens.planUsage()
        #expect(usage.hosts.map(\.id) == [.host(Self.studio.id), .host(Self.httpsStudio.id)])
        #expect(usage.hosts.map(\.name) == ["Studio", "Studio HTTPS"])
        #expect(usage.host == model.selection)

        usage.select(host: .host(Self.httpsStudio.id))
        usage.disappeared()
        #expect(model.screens.planUsage().host == .host(Self.httpsStudio.id))
    }

    @Test("方案用量的查詢成本:SSH 主機經主機服務需要傳輸;沒有主機服務傳輸的 Demo 組合沒有來源(不跑 SSH 腳本,#783);HTTPS 主機不支援、不連線")
    func planUsageCostFollowsConnection() async {
        let store = MemoryHostStore()
        store.hosts = [Self.studio, Self.httpsStudio]
        let real = FakeHost()
        let hostConsent = InMemoryHostWriteConsentStore()
        hostConsent.grant("claude-usage", host: Self.httpsStudio.id.uuidString)
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostConsent: hostConsent, makeChannel: ChannelFactory(real).make)
        model.load()
        let usage = model.screens.planUsage()
        usage.appeared()

        #expect(usage.cost == .transfer)
        usage.select(host: .demo)
        #expect(usage.cost == nil)
        usage.select(host: .host(Self.httpsStudio.id))
        await usage.untilIdle()
        #expect(usage.cost == nil)
        #expect(usage.state == .unsupportedConnection)
        usage.disappeared()
        #expect(await real.executions.isEmpty)
    }

    @Test("Codex 的方案用量:SSH 主機經主機服務(需要傳輸);沒有主機服務傳輸的 Demo 組合沒有來源;HTTPS 主機不支援")
    func codexPlanUsageFollowsConnection() async {
        let store = MemoryHostStore()
        store.hosts = [Self.studio, Self.httpsStudio]
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        model.load()
        let usage = model.screens.planUsage()
        usage.select(agent: .codex)

        #expect(usage.cost == .transfer)
        usage.select(host: .demo)
        #expect(usage.cost == nil)
        usage.select(host: .host(Self.httpsStudio.id))
        #expect(usage.cost == nil)
        usage.disappeared()
    }

    @Test("移除主機：從儲存刪除、清除該主機的所有主機寫入同意，選取改回其他主機或 Demo")
    func removingHostRevokesConsent() async throws {
        let store = MemoryHostStore()
        var other = Self.studio
        other.id = UUID()
        other.name = "Zeta"
        store.hosts = [Self.studio, other]
        let hostConsent = InMemoryHostWriteConsentStore()
        hostConsent.grant("claude-usage", host: Self.studio.id.uuidString)
        hostConsent.grant("theme", host: Self.studio.id.uuidString)
        hostConsent.grant("claude-usage", host: other.id.uuidString)
        // 使用者標成未讀的記號(#1721)跟著主機的偏好一起清。
        let preferences = InMemoryHostChatPreferencesStore()
        for id in [Self.studio.id, other.id] {
            preferences.store(for: .host(id)).save(ChatPreferences(markedUnread: ["s1"]))
        }
        let model = HostsModel(
            store: store, demoChannel: InertHostChannel(), preferences: preferences, hostConsent: hostConsent, makeChannel: ChannelFactory().make)
        model.load()

        try await model.delete(Self.studio.id)

        #expect(preferences.store(for: .host(Self.studio.id)).load().markedUnread.isEmpty)
        #expect(preferences.store(for: .host(other.id)).load().markedUnread == ["s1"])

        #expect(store.hosts.map(\.id) == [other.id])
        #expect(model.rows.map(\.id) == [other.id])
        #expect(model.selection == .host(other.id))
        #expect(!hostConsent.isGranted("claude-usage", host: Self.studio.id.uuidString))
        #expect(!hostConsent.isGranted("theme", host: Self.studio.id.uuidString))
        #expect(hostConsent.isGranted("claude-usage", host: other.id.uuidString))

        try await model.delete(other.id)
        #expect(model.selection == .demo)
    }
}

/// 記下診斷紀錄(不給使用者看的那種)。
@MainActor
final class RecordingDiagnosticLog {
    private(set) var messages: [String] = []
    var log: DiagnosticLog { DiagnosticLog { [weak self] message in self?.messages.append(message) } }
}
