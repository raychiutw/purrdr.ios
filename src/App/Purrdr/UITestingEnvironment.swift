import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDemo
import PurrdrDesign
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrNotificationContent
import PurrdrSSH
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// UI 測試環境 adapter(#565):以 `-uiTesting` 啟動,一律只用 Demo 主機:主機與偏好存在記憶體、不碰 Keychain、
/// 任何主機的通道也都是 Demo 主機、不連網路。各種測試情境由 `LaunchConfiguration` 的型別化值決定。
@MainActor
enum UITestingEnvironment {
    /// 閃退提示「已提示」狀態:放在專用的 suite(不碰正式設定),每次啟動重置(#632)。
    private static func crashNoticeStore() -> any CrashNoticeStoring {
        let name = "com.raychiu.purrdr.ui-testing.crash-notice"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return UserDefaultsCrashNoticeStore(defaults: defaults)
    }

    static func make(_ configuration: LaunchConfiguration) -> LaunchEnvironment {
        // 清掉上一個測試留在 UserDefaults 的設定頁偏好,測試之間沒有順序依賴(#370)。
        if let domain = Bundle.main.bundleIdentifier {
            UITestingPreferences.resetPersistedState(in: .standard, domain: domain)
        }
        // 「已停止」結果停久一點(#740):UI 查詢偶爾被卡住好幾秒,2 秒的預設會在測試看到前就收起。
        ConversationModel.stoppedResultDuration = .seconds(6)
        let tailscaleCheck = TailscaleCheckModel()
        let demo = DemoHost(
            scenario: configuration.demoScenario.demoHostScenario, tailscaleCheck: tailscaleCheck.observer,
            previewColors: DemoPreviewColors(light: BrandHex.light, dark: BrandHex.dark),
            agentSource: configuration.demoAgentSource.flatMap { source in
                switch source {
                case .notPaired: nil
                case .connected: .available
                case .notRunning: .notRunning
                case .reconnectRequired: .reconnectRequired
                case .unsupportedVersion: .unsupportedVersion
                }
            },
            hasUnpairedOrca: configuration.demoAgentSource == .notPaired)
        let partition = MemberPartition()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let usesFakeBackend = configuration.member.usesFakeBackend
        let seedTraffic: (@MainActor (TrafficMeter) -> Void)? = configuration.seedsDataUsage ? { @MainActor meter in UITestingEnvironment.seedLaunchTraffic(meter) } : nil
        let pushParts = LaunchEnvironment.PushParts(
            platform: UITestingPushPlatform(isAuthorized: usesFakeBackend), store: InMemoryPushPairingStore(partition: partition),
            loadDevice: {
                let model: PushDeviceModel = UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
                return PushDeviceIdentity(id: PushDeviceID(rawValue: UITestingBackendTransport.thisDeviceID)!, name: model.rawValue, model: model)
            },
            hostNames: nil,
            testSender: UITestingPushTestSender(fails: configuration.pushTestFails))
        let inputSources = LaunchEnvironment.InputSources(
            pairingCodeScan: pairingCodeScanSource(configuration.pairingScan, relayMode: configuration.enablesRelayMode),
            recentPhotos: recentPhotoSource(configuration.recentPhotos),
            // `-uiTestingSimulatedVideo`:「影片」不開相簿挑選器(XCUITest 操作不了)(#474)。
            video: configuration.simulatesVideo ? .simulated : .system,
            // `-uiTestingSimulatedFileUpload`:檔案 tab 的上傳不開文件挑選器(#626)。
            fileUpload: configuration.simulatesFileUpload ? .simulated : .system)
        // `-uiTestingOversizedClipboard`:終端機貼上失敗的說明要有確定的觸發(#626)。
        if configuration.seedsOversizedClipboard {
            UIPasteboard.general.string = String(repeating: "x", count: 300 * 1024)
        }
        // `-uiTestingLargeImageClipboard`:貼上大照片要走原始資料、不卡畫面(#687)。12MP 的 JPEG 原始資料。
        if configuration.seedsLargeImageClipboard {
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: format)
            let jpeg = renderer.jpegData(withCompressionQuality: 0.8) { context in
                let colors = [PaletteColor.accent.uiColor.cgColor, PaletteColor.statusNeedsYou.uiColor.cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil) {
                    context.cgContext.drawLinearGradient(
                        gradient, start: .zero, end: CGPoint(x: 4032, y: 3024), options: [])
                }
            }
            UIPasteboard.general.setItems([[UTType.jpeg.identifier: jpeg]], options: [.localOnly: true])
        }
        let viewFlags = LaunchEnvironment.ViewFlags(
            allowsTestingLinks: true, usesTestingSignIn: configuration.usesTestingSignIn,
            tracksReadingDrift: configuration.tracksReadingDrift,
            hidesOtherAgentsWaiting: configuration.hidesOtherAgentsWaiting,
            reportsAnimations: configuration.reportsAnimations)
        let hitchLog = DiagnosticLogFile(
            directory: FileManager.default.temporaryDirectory.appending(path: "purrdr-ui-testing-hitch-\(UUID().uuidString)"))
        // `-uiTestingRelayMode`:這支手機已有一個中繼服務,中繼模式選項才出現;部署走不到網路(UI 測試不部署)。
        let session = memberSession(configuration.member)
        let relayServices = InMemoryRelayServiceStore()
        if configuration.enablesRelayMode {
            relayServices.upsert(RelayService(
                accountID: "0123456789abcdef0123456789abcdef", relayURL: "wss://purrdr-relay.ui-testing.workers.dev", version: "1.0.0"))
        }
        let relayBinding = configuration.enablesRelayMode
            ? RelayBindingModel(
                services: relayServices, tokens: InMemoryRelayTokenStore(), transport: UITestingCloudflareTransport(), artifact: nil)
            : nil
        relayBinding?.load()
        let offlineSettings = InMemoryOfflineContentSettings()
        let conversationCache = MemoryFrontedConversationCache(
            base: OfflineContentCache(base: InMemoryConversationCache(), settings: offlineSettings))
        return LaunchEnvironment(
            // 關掉動畫,XCTest 每次互動前等動畫結束的 1 秒左右就不用等(#374);要驗動畫本身的測試帶 `-uiTestingAnimations`。
            disablesAnimations: configuration.disablesAnimations,
            chatSeenStore: InMemoryChatSeenStore(),
            offlineContent: OfflineContentModel(storage: conversationCache, settings: offlineSettings),
            memberSession: session,
            relayBinding: relayBinding,
            partition: partition,
            // 轉移訂閱、撤銷其他裝置前確認是本人(#409);替身一律通過。
            deviceOwner: UITestingDeviceOwnerAuthenticator(),
            plusStore: UITestingPlusStore(),
            // 預設開啟(Debug 的值),`-uiTestingPlusOff` 模擬上架版。
            plusAvailability: configuration.disablesPlus ? .disabled : .enabled,
            // 推播(#29):不請求權限、不註冊 APNs、配對只在記憶體;假後台的會員把通知權限當作已允許。
            push: pushParts,
            makeHosts: { push, meter in
                hosts(
                    configuration, demo: demo, tailscaleCheck: tailscaleCheck, conversationCache: conversationCache, push: push,
                    trafficMeter: meter)
            },
            // UI 測試預設就在 Demo 模式;有種主機、`-uiTestingNoHosts` 時不在,`-selectDemo` 強制在(#741;規則在 `LaunchConfiguration`)。
            startsInDemoMode: configuration.startsInDemoMode,
            trafficStore: InMemoryTrafficStore(days: configuration.seedsDataUsage ? seededTrafficDays() : []),
            relayUsageStore: InMemoryRelayUsageStore(),
            seedTraffic: seedTraffic,
            // 只在記憶體計數、不叫出系統的評分對話框(會擋住後面的操作)。
            liveActivity: LaunchEnvironment.LiveActivityParts(
                controller: NoLiveActivityController(areActivitiesEnabled: !configuration.disablesLiveActivity), snapshot: InMemoryLiveActivitySnapshot(), widgets: NoWidgetReloader(),
                choices: InMemoryLiveActivityChoiceStore(LiveActivityChoices(hintAcknowledged: true))),
            reviewPrompt: ReviewPrompt(store: InMemoryReviewPromptStore(), appVersion: version) {},
            // 主機同步:不讀寫這台模擬器的 UserDefaults(後台是 backend.invalid,開啟時一律提示需要 Purrdr Plus)。
            hostSyncStore: InMemoryHostSyncStore(partition: partition),
            // 每次啟動各用一個新資料夾:模擬器的 tmp 會跨測試保留,共用同一個資料夾會讓前面測試捲動留下的記錄
            // 殘留到「還沒有記錄」的測試(也會越積越大)。
            hitchLog: hitchLog,
            diagnosticEvents: .discarding,
            crashNoticeStore: Self.crashNoticeStore(),
            recordsUITestingCrash: configuration.recordsUITestingCrash,
            subscribesToMetricKit: false,
            // 預設當作看過歡迎頁(不擋住其他測試);`-showWelcome` 測歡迎頁本身。
            welcomeStore: InMemoryWelcomeStore(hasSeen: !configuration.showsWelcome),
            inputSources: inputSources,
            viewFlags: viewFlags,
            appLock: appLock(configuration))
    }

    // MARK: 主機清單

    private static func hosts(
        _ configuration: LaunchConfiguration, demo: DemoHost, tailscaleCheck: TailscaleCheckModel,
        conversationCache: any ConversationCache, push: PushService, trafficMeter: TrafficMeter
    ) -> HostsDependencies {
        // 祕密只放記憶體;裝置金鑰是軟體金鑰(模擬器沒有 Secure Enclave)。
        let credentials = HostCredentials(secrets: EphemeralHostSecretStore(), deviceKey: EphemeralDeviceKey())
        let seeded = configuration.seededHosts
        // 連線方式的憑證模組:建立一次(#1383),HostsModel 與畫面 model 共用;撤銷連線不過撥號閘門,所以先用沒有閘門的存取建,再換上它的閘門。
        let makeChannel: @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel = { endpoint, pin, _ in
            if configuration.promptsHostKey, pin == nil { return DemoHostKeyPromptChannel() as any HostChannel }
            if endpoint.host == unreachableHost.ssh?.endpoint.host || endpoint.host == failoverHost.ssh?.endpoint.host {
                return DemoUnreachableChannel() as any HostChannel
            }
            return demo
        }
        let baseHostService = HostServiceAccess.uiTesting(
            base: HTTPSHostConnection(transport: DemoHostServiceTransport(host: demo), deviceToken: { "demo-device-token" }),
            hostServiceVersion: configuration.hostServiceIsOutdated ? "0.29.1" : FixedHostServiceReleases.uiTestingLatestVersion,
            pairedHosts: seeded.contains(.pairedHTTPS) ? [pairedHTTPSHost.id] : [],
            // `-demoFailover`:第二組(HTTPS)已配對;第一組(SSH 橋接)一律連不上。
            pairedConnections: seeded.contains(.failoverBox) ? [(failoverHost.id, failoverBackupID)] : [],
            // `-seedUnreachableHost`:Build Box 的橋接也連不上,清單列才會顯示警告與「Couldn’t connect through …」。
            unreachableBridgeHosts: Set((seeded.contains(.failoverBox) ? [failoverHost.id] : []) + (seeded.contains(.buildBox) ? [unreachableHost.id] : [])),
            // 檔案頁與資料夾瀏覽的內容來自 Demo 的主機服務(#783)。
            directory: HTTPSHostConnection(transport: DemoHostServiceTransport(host: demo), deviceToken: { "demo-device-token" }),
            // `-uiTestingRelayMode`:中繼配對與啟用走假的,不連網路(#1098)。
            relayFakes: configuration.enablesRelayMode,
            // 有示範的對話來源時,HTTPS 直連的主機是沒有它的那一台:兩台主機、其中一台沒有對應的工具(#1741)。
            direct: configuration.demoAgentSource == nil
                ? nil : HTTPSHostConnection(transport: DemoHostServiceTransport(host: DemoHost()), deviceToken: { "demo-device-token" }))
        let diagnostics = DiagnosticLog.system(category: "hosts")
        let connection = ConnectionCredentials.assemble(
            environment: RevocationEnvironment(
                makeChannel: makeChannel, credentials: credentials, hostService: baseHostService, pushService: push,
                trafficMeter: { trafficMeter }, diagnostics: diagnostics))
        return HostsDependencies(
            stores: HostsStores(
                hosts: EphemeralHostStore(hosts: seededHosts(seeded)), selection: InMemoryHostSelectionStore(configuration.selectsDemo ? .demo : nil),
                currentHost: InMemoryCurrentHostStore(), chatSort: InMemoryChatSortStore(), planUsageSelection: InMemoryPlanUsageSelectionStore(),
                usageDisplay: UsageDisplaySetting(), hostPicker: InMemoryHostPickerStore(),
                // 每次啟動都從空白的釘選、靜音與主機圖示開始,不讀寫這台模擬器的 UserDefaults。
                chatPreferences: InMemoryHostChatPreferencesStore(), hostIcons: InMemoryHostIconStore(),
                conversationCache: conversationCache,
                skeletonRowCounts: InMemorySkeletonRowCountStore(), offlineQueues: InMemoryOfflineQueueStore(),
                hostConsent: InMemoryHostWriteConsentStore(), demoConsent: InMemoryHostWriteConsentStore(),
                // 檔案管理開關預設關(ADR-0031);UI 測試的檔案流程預設視為已開啟。
                fileManagementSettings: InMemoryFileManagementSettings(defaultsOn: !configuration.fileManagementStartsOff),
                // 每次啟動都從「沒有記錄(聊天)」開始(#1193)。
                agentRegistrations: InMemoryAgentRegistrations(), chatModes: InMemoryChatModes(),
                lastChat: InMemoryLastChatStore(configuration.seedsLastChat ? ChatRoute(host: .host(unreachableHost.id), paneID: "w1:p1") : nil)),
            demo: HostsDemo(
                channel: demo, files: DemoHostFileFetcher(),
                // 示範主機在 UI 測試要明確開啟(`-demoCompanions`),其他測試的列表才不會多出它們的列(正式的 Demo 模式一律有)。
                companions: configuration.showsDemoCompanions ? DemoCompanions.make(demo) : [], reset: { await demo.resetSession() },
                hostService: DemoHostServiceTransport(host: demo)),
            connectivity: HostsConnectivity(
                connection: connection,
                // 最新的主機服務版本固定,不連 GitHub(#362)。
                hostServiceUpdates: HostServiceUpdates(releases: configuration.hostServiceIsOutdated ? FixedHostServiceReleases.uiTestingAfterUpdate : .uiTesting, store: InMemoryHostServiceUpdateStore()),
                tailscaleCheck: tailscaleCheck),
            services: HostsServices(
                push: push,
                // UI 測試的圖片副本放暫存資料夾,不留在 app 的資料裡。
                attachmentStore: FileAttachmentStore(directory: FileManager.default.temporaryDirectory.appending(path: "Attachments")),
                // 模型目錄:UI 測試不給,不連網路。
                publicModelCatalog: nil,
                diagnostics: diagnostics, sleep: Sleeping.task,
                // 剛換上來的請求卡暫不收回答(#1705):UI 測試不擋,規則在 `AnswerHoldTests`。
                answerHoldSleep: nil))
    }

    // MARK: 會員

    /// UI 測試模式:權杖只放記憶體(不碰 Keychain)、後台指向不存在的位址(不連網路)。
    /// 假後台的會員情境改用 app 的 `UITestingBackendTransport`(帳號頁的開通流程,#246)。
    private static func memberSession(_ scenario: LaunchConfiguration.MemberScenario) -> MemberSession {
        let deviceID: @Sendable () -> String? = { UITestingBackendTransport.thisDeviceID }
        switch scenario {
        case .loading:
            // 後台一直沒回應、本機沒有上次的會員資料:帳號頁停在第一次載入的骨架(#496)。
            return MemberSession(
                transport: UITestingHangingBackend(), tokenStore: InMemoryTokenStore(refreshToken: UITestingBackendTransport.refreshToken),
                deviceID: deviceID)
        case .none:
            return MemberSession(
                transport: URLSessionBackendTransport(baseURL: URL(string: "https://backend.invalid")!), tokenStore: InMemoryTokenStore(),
                deviceID: deviceID, diagnostics: { _ in }, supportsSignInOnly: true)
        default:
            let backend = backendTransport(scenario)
            let tokens = backend.startsSignedIn ? InMemoryTokenStore(refreshToken: UITestingBackendTransport.refreshToken) : InMemoryTokenStore()
            return MemberSession(transport: backend, tokenStore: tokens, deviceID: deviceID, supportsSignInOnly: true)
        }
    }

    /// 假後台的各會員情境(只在 `scenario.usesFakeBackend` 時呼叫)。
    private static func backendTransport(_ scenario: LaunchConfiguration.MemberScenario) -> UITestingBackendTransport {
        switch scenario {
        case .plus: UITestingBackendTransport(scenario: .active)
        // 帳號頁「登入方式」新增 Google 時發現它已屬另一個會員(合併確認,#410)。
        case .linkMerge: UITestingBackendTransport(scenario: .none, linkFindsAnotherMember: true)
        case .member: UITestingBackendTransport(scenario: .none)
        // 沒登入且這個帳號沒有會員:登入頁擋下並問要不要加入(#453)。
        case .noMember: UITestingBackendTransport(scenario: .none, startsSignedIn: false, hasNoMember: true)
        case .none, .loading: preconditionFailure("沒有假後台的會員情境")
        }
    }

    // MARK: 輸入來源與 App 鎖

    /// App 鎖:UI 測試用替身與另一個 UserDefaults suite,`-uiTestingAppLock` 以已開啟啟動。
    private static func appLock(_ configuration: LaunchConfiguration) -> AppLock {
        let suiteName = "uiTesting.appLock"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(configuration.appLockEnabled, forKey: AppLock.enabledKey)
        return AppLock(authenticator: UITestingDeviceOwnerAuthenticator(), defaults: defaults)
    }

    /// 「＋」面板的替身照片;沒帶旗標就是沒有相簿權限。UI 測試一律不碰系統相簿。
    private static func recentPhotoSource(_ photos: LaunchConfiguration.RecentPhotos) -> RecentPhotoSource {
        switch photos {
        case .few: .simulated(count: 6)
        case .denied: .simulatedDenied
        }
    }

    /// `-uiTestingPairingScan`:掃描畫面一開就像掃到配對 QR code;`-uiTestingCameraDenied`:沒有相機權限。
    /// `relayMode`(`-uiTestingRelayMode`):掃到的是帶中繼欄位的 QR code(#1098)。
    private static func pairingCodeScanSource(_ scan: LaunchConfiguration.PairingScan, relayMode: Bool) -> PairingCodeScanSource {
        switch scan {
        case .cameraDenied: .simulatedCameraDenied
        case .camera: .camera
        case .simulatedAtHome:
            // 第二次掃描換一組配對碼:放棄過的碼不能再用。`PEND-0002` 永遠停在等待核准(取消鈕才按得到)。
            .simulatedSequence(SimulatedScans(["PEND-0002", "PEND-0001", "PEND-0002"].map {
                "purrdr://pair?address=https%3A%2F%2F192.168.1.20%3A47821&code=\($0)"
            }))
        case .simulatedForBeta:
            .simulated(payload: "purrdr-beta://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net&code=K7QM-2XPA")
        case .simulated:
            .simulated(
                payload: relayMode
                    ? RelayUITestingFakes.simulatedScanPayload
                    : "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net%3A8443&code=K7QM-2XPA")
        }
    }

    // MARK: 種子資料

    /// UI 測試情境 `-seedDataUsage`(#354):過去 29 天的用量(Studio Mac 每天 Wi-Fi 20 MB 加行動網路 3 MB、Build Box 每天 1 MB、
    /// 已刪除的主機 2 MB),搭配 `-seedHost`、`-seedUnreachableHost`。
    private static func seededTrafficDays() -> [TrafficDay] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (1...29).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            return TrafficDay(day: key, hosts: [
                seededHost.id.uuidString: [
                    .wifi: TrafficBytes(sent: 2_000_000, received: 18_000_000),
                    .cellular: TrafficBytes(sent: 1_000_000, received: 2_000_000),
                ],
                unreachableHost.id.uuidString: [.wifi: TrafficBytes(sent: 0, received: 1_000_000)],
                "9E9E9E9E-0000-4000-8000-000000000001": [.wifi: TrafficBytes(sent: 0, received: 2_000_000)],
            ])
        }
    }

    /// 今天與這次開啟:Studio Mac 行動網路 2 MB(送出 0.5、收到 1.5)加 Wi-Fi 收到 8 MB,共 10 MB。
    fileprivate static func seedLaunchTraffic(_ meter: TrafficMeter) {
        let id = seededHost.id.uuidString
        meter.setNetwork(.cellular)
        meter.record(hostID: id, direction: .sent, bytes: 500_000)
        meter.record(hostID: id, direction: .received, bytes: 1_500_000)
        meter.setNetwork(.wifi)
        meter.record(hostID: id, direction: .received, bytes: 8_000_000)
    }

    /// `-seedHost`:已存一台主機(通道仍是 Demo 主機),測主機清單的管理動作。
    private static let seededHost = HostConfiguration(
        id: UUID(uuidString: "5EED0000-0000-4000-8000-000000000001")!, name: "Studio Mac",
        endpoint: SSHEndpoint(host: "studio-mac", username: "demo"), operatingSystem: .macOS)

    /// `-seedUnreachableHost`:再存一台連不上的主機(多主機合併列表,#39)。
    private static let unreachableHost = HostConfiguration(
        id: UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!, name: "Build Box",
        endpoint: SSHEndpoint(host: "build-box.invalid", username: "demo"), operatingSystem: .linux)

    /// `-seedUnpairedHTTPSHost`:主機同步帶來、這支裝置還沒配對的 HTTPS 主機(#63)。
    private static let unpairedHTTPSHost = HostConfiguration(
        id: UUID(uuidString: "5EED0000-0000-4000-8000-000000000003")!, name: "Studio HTTPS",
        hostService: HostServiceAddress("studio.tail1234.ts.net")!)

    /// `-seedPairedHTTPSHost`:這支裝置已配對好的 HTTPS 主機(主機頁的已配對裝置區塊,#291)。
    private static let pairedHTTPSHost = HostConfiguration(
        id: UUID(uuidString: "5EED0000-0000-4000-8000-000000000006")!, name: "Studio",
        hostService: HostServiceAddress("studio.tail1234.ts.net")!)

    /// `-demoFailover`(#1271):兩組連線方式的主機。第一組 Tailscale SSH 一律連不上、第二組 HTTPS 正常;
    /// 自動備援開著、已記下主機身分,所以連續失敗後會改用第二組,狀態卡出現「Using backup」。
    private static let failoverBackupID = ConnectionID(UUID(uuidString: "5EED0000-0000-4000-8000-0000000000F2")!)
    private static let failoverHost: HostConfiguration = {
        var host = HostConfiguration(
            id: UUID(uuidString: "5EED0000-0000-4000-8000-0000000000F1")!, name: "Failover Box",
            endpoint: SSHEndpoint(host: "failover-box.invalid", username: "demo"), operatingSystem: .macOS
        ).addingConnection(
            .https(HostServiceAddress("failover.tail1234.ts.net")!), id: failoverBackupID,
            identityPin: HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww"))
        host.automaticFailover = true
        return host
    }()

    private static func seededHosts(_ seeded: LaunchConfiguration.SeededHosts) -> [HostConfiguration] {
        (seeded.contains(.failoverBox) ? [failoverHost] : [])
            + (seeded.contains(.studioMac) ? [seededHost] : []) + (seeded.contains(.buildBox) ? [unreachableHost] : [])
            + (seeded.contains(.unpairedHTTPS) ? [unpairedHTTPSHost] : [])
            + (seeded.contains(.pairedHTTPS) ? [pairedHTTPSHost] : [])
    }
}

/// UI 測試的 Cloudflare:不連網路,任何請求都失敗。
private struct UITestingCloudflareTransport: CloudflareTransport {
    func send(_ request: CloudflareRequest) async throws -> CloudflareResponse {
        throw URLError(.notConnectedToInternet)
    }
}
