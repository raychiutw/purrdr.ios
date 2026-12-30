import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDemo
import PurrdrDesign
import PurrdrFeatures
import PurrdrNotificationContent
import PurrdrSSH
import StoreKit
import SwiftUI
import UIKit

/// 正式環境 adapter(#565):真 Keychain、真 SSH、真後台、真 StoreKit。
/// `-demo*` 情境旗標在正式啟動也有效(Demo 主機的內容),其餘 UI 測試旗標一律忽略。
@MainActor
enum ProductionEnvironment {
    static func make(_ configuration: LaunchConfiguration) -> LaunchEnvironment {
        // 重裝清理(#580):刪 App 後 Keychain 項目還在;必須在任何 Keychain 存放區被讀之前。
        ReinstallGuard.system().run()
        // 主機服務位址的規則(#696):app 入口唯一讀 build setting(`PURRDR_ALLOW_LOCAL_HOST_SERVICE` →
        // Info.plist `PurrdrAllowLocalHostService`)的地方,要在任何主機設定被讀進來之前。Release 只收 https。
        HostServiceAddress.Policy.current = HostServiceAddress.Policy(
            infoValue: Bundle.main.object(forInfoDictionaryKey: "PurrdrAllowLocalHostService"))
        // Tailscale SSH check mode 的提示:所有主機通道共用。
        let tailscaleCheck = TailscaleCheckModel()
        // 診斷事件(#688):連線事件進可分享的診斷檔,受「操作記錄」開關控制(閃退照舊一律記錄)。
        let hitchLog = DiagnosticLogFile.applicationSupport()
        let diagnosticEvents = DiagnosticEvents(
            sink: hitchLog, isEnabled: { HitchLogSettings.isEnabled(.standard) }, ordinals: .userDefaults(.standard))
        let demo = DemoHost(
            scenario: configuration.demoScenario.demoHostScenario, tailscaleCheck: tailscaleCheck.observer,
            previewColors: DemoPreviewColors(light: BrandHex.light, dark: BrandHex.dark),
            agentSource: .available)
        // 對話快取(#356):存在這支裝置的本機 SQLite(Caches,排除備份);前面再放一層記憶體快取(最近開過的聊天)。
        // 使用者可以看用量、清除與關閉(#1724):開關與依序寫入在 `OfflineContentCache`。
        let offlineSettings = UserDefaultsOfflineContentSettings()
        let cache = MemoryFrontedConversationCache(
            base: OfflineContentCache(
                base: SQLiteConversationCache(file: URL.cachesDirectory.appending(path: "Purrdr/conversations.sqlite")),
                settings: offlineSettings, report: DiagnosticLog.systemNotice(category: "offlineContent")))
        // 通知與主機同步的本機狀態依會員分區(#405);升級時清掉舊的全域狀態(沒綁會員,登入後依會員重新整理)。
        let partition = MemberPartition()
        MemberLocalState.removeLegacyGlobalState()
        // 這支裝置在後台的 id(推播裝置 id,Keychain);讀不到是 `nil`。
        let currentBackendDeviceID: @Sendable () -> String? = { (try? KeychainPushDeviceID().load())?.backendValue }
        let session = MemberSession(
            transport: URLSessionBackendTransport(baseURL: BackendConfiguration.baseURL), tokenStore: KeychainTokenStore(),
            // 登入時帶這支裝置的 id(與推播共用,Keychain);讀不到時不帶,照常登入。
            deviceID: currentBackendDeviceID,
            diagnostics: MemberLog.events(diagnosticEvents),
            // 後台 `createMember: false`(purrdr.server#34 已上線):登入頁查無會員不新建,改問要不要加入(#434、#453)。
            supportsSignInOnly: true)
        // 舊版把「已進入範例主機」記在這裡;Demo 模式不持久化(#741),清掉殘留。
        UserDefaults.standard.removeObject(forKey: "demoHostEnabled")
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        // 中繼服務清單(#1311、#1329):權杖存 Keychain、清單存本機,都依 Cloudflare 帳號區分,與會員無關;不呼叫後台。
        let relayServices = UserDefaultsRelayServiceStore()
        let relayTokens = KeychainRelayTokenStore()
        let relayBinding = RelayBindingModel(
            services: relayServices, tokens: relayTokens, transport: URLSessionCloudflareTransport(),
            artifact: RelayBundledArtifact.load())
        relayBinding.load()
        // 權杖到期提醒(#1313、#1329):與清單共用權杖庫,每天最多查一次 Cloudflare,只在存有該權杖的手機提醒。
        let relayTokenExpiry = RelayTokenExpiryModel(
            monitor: RelayTokenExpiryMonitor(
                transport: URLSessionCloudflareTransport(), services: relayServices, tokens: relayTokens,
                log: UserDefaultsRelayTokenCheckLog(), scheduler: SystemRelayExpiryNotifier()))
        relayBinding.onServicesChanged = { await relayTokenExpiry.refresh() }
        return LaunchEnvironment(
            disablesAnimations: false,
            chatSeenStore: UserDefaultsChatSeenStore(),
            offlineContent: OfflineContentModel(storage: cache, settings: offlineSettings),
            memberSession: session,
            relayBinding: relayBinding,
            relayTokenExpiry: relayTokenExpiry,
            partition: partition,
            deviceOwner: SystemDeviceOwnerAuthenticator(),
            // StoreKit:在 Xcode 執行時,scheme 指定的 StoreKit 設定檔(src/App/Purrdr.storekit)提供商品,不連 App Store。
            plusStore: StoreKitPlusStore(),
            // app 入口唯一讀 build setting(`PURRDR_PLUS_ENABLED` → Info.plist `PurrdrPlusEnabled`)的地方。
            plusAvailability: PlusAvailability(infoValue: Bundle.main.object(forInfoDictionaryKey: "PurrdrPlusEnabled")),
            push: LaunchEnvironment.PushParts(
                platform: PushAppDelegate.platform, store: UserDefaultsPushPairingStore(partition: partition),
                // 這支裝置(#266):推播 id 存 Keychain(讀不到時稍後再試),名稱預設是系統的裝置名稱。
                loadDevice: {
                    let model: PushDeviceModel = UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
                    let name = PushDeviceIdentity.validName(UIDevice.current.name) ?? model.rawValue
                    return PushDeviceIdentity(id: try KeychainPushDeviceID().load(), name: name, model: model)
                },
                // 主機名稱對應表放 App Group,Notification Service Extension 用它補通知副標題(#431)。
                hostNames: UserDefaultsPushHostNames(),
                pendingRevocations: KeychainPendingPushRevocations(),
                // 測試通知:後台與主機外掛目前沒有這條路徑,正式 app 不提供。
                testSender: nil),
            makeHosts: { push, trafficMeter in
                // 公鑰註解只帶裝置種類(「iPhone」「iPad」),不帶使用者取的裝置名稱。
                let credentials = HostCredentials(
                    secrets: KeychainHostSecretStore(), deviceKey: SecureEnclaveDeviceKey(comment: "purrdr@\(UIDevice.current.model)"))
                // 釘選、靜音依主機分開(#39);舊版沒有主機身分的資料在第一次啟動時丟棄。
                let skeletonRowCounts = UserDefaultsSkeletonRowCountStore()
                let makeChannel: @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel = { endpoint, pin, credential in
                    SSHHostChannel(
                        endpoint: endpoint, hostKeyPin: pin, credential: credential, tailscaleCheck: tailscaleCheck.observer,
                        // 連線診斷(#133):Console 篩 subsystem com.raychiu.purrdr、category ssh。
                        diagnostics: SSHConnectionLog.events(diagnosticEvents, host: endpoint.host))
                }
                let baseHostService = HostServiceAccess.system(
                    deviceName: AppDeviceName.current,
                    appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                    diagnostics: diagnosticEvents,
                    // 中繼模式(purrdr.host#ADR-0032):房間金鑰協定,不經後台、不需要會員;app 金鑰依主機存 Keychain。
                    relay: RelayRuntime(appKeys: KeychainRelayAppKeyStore(), diagnostics: diagnosticEvents))
                let diagnostics = DiagnosticLog.system(category: "hosts")
                // 連線方式的憑證模組:全 app 唯一一個(#1383、ADR-0036),建立後交給 HostsModel 與各畫面 model;
                // 撤銷連線不過撥號閘門,所以先用沒有閘門的存取建,再換上它的閘門。
                let connection = ConnectionCredentials.assemble(
                    environment: RevocationEnvironment(
                        makeChannel: makeChannel, credentials: credentials, hostService: baseHostService, pushService: push,
                        trafficMeter: { trafficMeter }, diagnostics: diagnostics))
                return HostsDependencies(
                    stores: HostsStores(
                        hosts: KeychainHostStore(), selection: UserDefaultsHostSelectionStore(), currentHost: UserDefaultsCurrentHostStore(),
                        chatSort: UserDefaultsChatSortStore(),
                        planUsageSelection: UserDefaultsPlanUsageSelectionStore(), usageDisplay: UsageDisplaySetting(defaults: .standard),
                        hostPicker: UserDefaultsHostPickerStore(), chatPreferences: UserDefaultsHostChatPreferencesStore(),
                        hostIcons: UserDefaultsHostIconStore(), conversationCache: cache, skeletonRowCounts: skeletonRowCounts,
                        // 離線佇列存在 Keychain(僅此裝置、不進備份),App 重開仍在(#301、#575)。
                        offlineQueues: ProtectedOfflineQueueStore.system(),
                        // 主機寫入的同意(Claude 方案用量等):真主機存在 UserDefaults;Demo 主機的只在記憶體。
                        hostConsent: UserDefaultsHostWriteConsentStore(), demoConsent: InMemoryHostWriteConsentStore(),
                        // Agent 整合的同意與「之後再說」:每台主機一次,存在這支裝置(#828)。
                        // 檔案管理的開關與同意:每台主機一份,存在這支裝置(#1136)。
                        fileManagementSettings: UserDefaultsFileManagementSettings(),
                        // 升級登記:每台主機只做一次(#1488)。
                        agentRegistrations: UserDefaultsAgentRegistrations(),
                        // 每個聊天上次用的模式(聊天或終端機):存在這支裝置(#1193)。
                        chatModes: UserDefaultsChatModes(), lastChat: UserDefaultsLastChatStore(),
                        // 提問草稿(ADR-0020):app 重開還在,每台主機一個資料夾。
                        questionDraftsDirectory: URL.applicationSupportDirectory.appending(path: "QuestionDrafts", directoryHint: .isDirectory)),
                    demo: HostsDemo(
                        channel: demo, files: DemoHostFileFetcher(), companions: DemoCompanions.make(demo), reset: { await demo.resetSession() },
                        hostService: DemoHostServiceTransport(host: demo), creator: DemoSourceCreator(host: demo)),
                    connectivity: HostsConnectivity(
                        connection: connection,
                        // 最新的主機服務版本從 purrdr.host 的 GitHub Release 取得,主機服務發版時 app 不用改版號(#362)。
                        hostServiceUpdates: HostServiceUpdates(
                            releases: GitHubHostServiceReleases(), appEnvironment: BackendConfiguration.backend.environment,
                            store: UserDefaultsHostServiceUpdateStore(),
                            upgradePrompts: HostServiceUpgradePrompts(store: UserDefaultsHostServiceUpgradePromptStore())),
                        tailscaleCheck: tailscaleCheck),
                    services: HostsServices(
                        push: push, attachmentStore: FileAttachmentStore.app(),
                        // 模型目錄的公開來源(#385)。
                        publicModelCatalog: URLSessionPublicModelCatalog(),
                        diagnostics: diagnostics, sleep: Sleeping.task, answerHoldSleep: Sleeping.task))
            },
            // 正式啟動一律在非 Demo 模式(#741):避免把範例當真資料。
            startsInDemoMode: false,
            // 流量計量(#353):存在 Application Support(只在這支裝置)。
            trafficStore: FileTrafficStore(url: URL.applicationSupportDirectory.appending(path: "traffic-usage.json")),
            relayUsageStore: FileRelayUsageStore(url: URL.applicationSupportDirectory.appending(path: "relay-usage.json")),
            seedTraffic: nil,
            // 成功送出幾次 prompt 後請求評分(#34)。
            liveActivity: LaunchEnvironment.LiveActivityParts(
                controller: SystemLiveActivityController(diagnostics: diagnosticEvents), snapshot: UserDefaultsLiveActivitySnapshot(),
                widgets: SystemWidgetReloader(), choices: UserDefaultsLiveActivityChoiceStore(isExistingUser: UserDefaults.standard.object(forKey: "welcomeSeen") != nil)),
            reviewPrompt: ReviewPrompt(store: UserDefaultsReviewPromptStore(), appVersion: version) {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
                AppStore.requestReview(in: scene)
            },
            hostSyncStore: UserDefaultsHostSyncStore(partition: partition),
            hitchLog: hitchLog,
            diagnosticEvents: diagnosticEvents,
            crashNoticeStore: UserDefaultsCrashNoticeStore(),
            recordsUITestingCrash: false,
            subscribesToMetricKit: true,
            welcomeStore: UserDefaultsWelcomeStore(),
            inputSources: LaunchEnvironment.InputSources(pairingCodeScan: .camera, recentPhotos: .system, video: .system, fileUpload: .system),
            viewFlags: LaunchEnvironment.ViewFlags(
                allowsTestingLinks: false, usesTestingSignIn: false, tracksReadingDrift: false,
                hidesOtherAgentsWaiting: false, reportsAnimations: false),
            appLock: AppLock(authenticator: SystemDeviceOwnerAuthenticator(), defaults: .standard))
    }
}
