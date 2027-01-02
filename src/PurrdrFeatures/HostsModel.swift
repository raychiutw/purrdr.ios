import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent
import PurrdrHTTPS
import PurrdrSSH

public struct HostRow: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var subtitle: String
    public var session: String?
    public var isSelected: Bool
    /// 使用者替主機選的圖示;沒選過是預設圖示。
    public var icon: HostIcon
    /// HTTPS 主機在這支裝置還沒有裝置權杖(例如主機同步帶來的):要先連線配對。
    public var needsPairing: Bool
    /// 主機同步改了位址或 host key(#572):要使用者重新確認才連線。
    public var needsReconfirmation: Bool
    /// HTTPS 主機目前的主機服務版本(讀到之前、SSH 主機是 `nil`,#362)。
    public var hostServiceVersion: String?
    /// HTTPS 主機的主機服務比最新 Release 舊：可更新到的版本(#198)。
    public var hostServiceUpdate: String?
    /// 有可更新版本時，依這台主機已安裝的版本要執行的更新指令。
    public var hostServiceUpdateCommands: HostServiceUpdateCommands?

    public init(
        id: UUID, title: String, subtitle: String, session: String?, isSelected: Bool, icon: HostIcon = .default,
        needsPairing: Bool = false, needsReconfirmation: Bool = false, hostServiceVersion: String? = nil, hostServiceUpdate: String? = nil,
        hostServiceUpdateCommands: HostServiceUpdateCommands? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.session = session
        self.isSelected = isSelected
        self.icon = icon
        self.needsPairing = needsPairing
        self.needsReconfirmation = needsReconfirmation
        self.hostServiceVersion = hostServiceVersion
        self.hostServiceUpdate = hostServiceUpdate
        self.hostServiceUpdateCommands = hostServiceUpdateCommands
    }
}

/// Demo 的示範主機(#34):Demo 主機出現在列表時一起出現，演出多主機合併列表(含一台連不上)。
///
/// 不是已存主機：不在主機清單、不能編輯或刪除、不同步;通道由 composition root 給(Demo 主機或一律連不上的通道),
/// 永遠不連網路。
public struct DemoCompanionHost: Sendable {
    public var id: UUID
    public var name: String
    public var icon: HostIcon
    public var channel: any HostChannel
    /// 說主機服務協定的傳輸(#775);`nil` 時只走通道。
    public var hostService: (any HostServiceTransport)?

    public init(id: UUID, name: String, icon: HostIcon, channel: any HostChannel, hostService: (any HostServiceTransport)? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.channel = channel
        self.hostService = hostService
    }
}

/// 結束 Demo 模式後要回到哪裡。
public enum DemoExitDestination: Equatable, Sendable {
    /// 有已存主機:聊天列表。
    case chats
    /// 沒有已存主機:首次導覽頁。
    case welcome
}

/// 同一台主機用兩種連線方式各加了一次、等使用者決定要不要合併(#780)。
public struct PendingHostMerge: Equatable, Sendable {
    /// 留下的既有主機。
    public var keptID: UUID
    public var keptName: String
    /// 新加、合併後會消失的主機。
    public var addedID: UUID
    public var addedName: String

    public init(keptID: UUID, keptName: String, addedID: UUID, addedName: String) {
        self.keptID = keptID
        self.keptName = keptName
        self.addedID = addedID
        self.addedName = addedName
    }
}

/// 管理主機時的錯誤。
public enum HostManagementError: Error, Equatable {
    case emptyName
    case notFound
}

/// 主機清單與選取中主機(行為規格 F1.1、F1.3;#39)。
///
/// - 所有主機的 Agent 合併在同一個列表(`agentList`):每台主機各自一條主機通道、各自的 herdr client、
///   列表、列操作、草稿與推播開關(`HostMember`);一台連不上不影響其他台。
/// - 選取中主機只決定新聊天開在哪裡、列表排序與哪些列標示主機名、推播設定讀哪台;
///   切換不關閉、不重建任何連線。
/// - Demo 主機只在沒有已存主機、或使用者選了它時出現在列表。
/// - 選取存在本機(`HostSelectionStore`),重新啟動後選回同一台;存的主機已刪除時選第一台，沒有主機就選 Demo 主機。
/// - 編輯、刪除主機時關閉那台主機的連線;刪除也清掉它的對話快取、釘選／靜音、草稿與圖示。
@MainActor
@Observable
public final class HostsModel {
    public private(set) var selection: HostSelection = .demo
    public private(set) var hosts: [HostConfiguration] {
        get { roster.hosts }
        set {
            roster.replace(newValue)
            // 通知的副標題要顯示主機名稱(#431):名稱對應表由推播服務寫到 App Group。
            pushService?.updateHostNames(Dictionary(newValue.map { ($0.id.uuidString, $0.name) }, uniquingKeysWith: { first, _ in first }))
            publishPushProfiles()
        }
    }
    /// 等使用者確認的合併(#780):畫面問「要合併嗎」,確認才合併，不自動合併。
    public private(set) var pendingMerge: PendingHostMerge?
    /// 刪除主機時沒能還原掉的裝置公鑰(等使用者看過再清掉)。
    public private(set) var deviceKeyLeftBehind: DeviceKeyLeftBehind?
    /// 所有主機合併的 Agent 列表。
    public let agentList: MergedAgentListModel
    /// 讀不到已存主機時的說明。
    public private(set) var loadError: DisplayedError?
    /// Tailscale SSH check mode 的提示。所有主機通道共用;composition root 把它的 `observer` 交給主機通道。
    public let tailscaleCheck: TailscaleCheckModel
    /// 使用者新增、修改、刪除主機時通知(主機同步)。
    public weak var changeRecorder: (any HostChangeRecorder)?
    /// 對話作答的觸覺(composition root 注入系統觸覺;測試不播放)。
    public var haptics: any Haptics = SilentHaptics()
    /// 數據用量的流量計量(#353):建立主機連線時接上(之後建的連線才算;app 啟動時就設好)。
    public var trafficMeter: TrafficMeter?
    /// 中繼用量的每日統計(purrdr.ios#1355):只存這支裝置;app 啟動時由 composition root 換成檔案存放。
    public var relayUsageLog = RelayUsageLog(store: InMemoryRelayUsageStore())
    /// 新增聊天／續接的步驟與 SSH 關鍵請求的耗時(#635);由 composition root 接到診斷記錄，在載入主機(建立連線)前設定。
    public var operationTimings: OperationTimingSink?
    /// 成功送出幾次 prompt 後請求評分(#34);`nil` 時不請求。所有主機、所有聊天共用一份計數。
    public var reviewPrompt: ReviewPrompt?

    /// 主機名冊(#759):已存主機的清單、名稱、圖示與 Agent 設定;成員直接向它查。
    let roster: HostRoster
    var store: any HostStore { roster.store }
    /// 各主機的離線佇列(#301)。
    private let offlineQueues: HostOfflineQueues
    private let selectionStore: any HostSelectionStore
    private let currentHostStore: any CurrentHostStore
    private let chatSortStore: any ChatSortStore
    /// 用量區上次選的 Agent(用量區固定是那台主機)。
    let planUsageSelection: any PlanUsageSelectionStore
    /// 所有主機用量最後讀到的值(連不上時顯示上次的值)。
    let crossHostUsageCache = CrossHostUsageCache()
    /// 用量的「已用／剩餘」全域設定(#389):主機首頁用量區、context 與設定共用同一份。
    public let usageDisplay: UsageDisplaySetting
    /// 登入 Shell、檔案上次選的電腦(#245)。
    let hostPickerStore: any HostPickerStore
    private let demoChannel: any HostChannel
    /// Demo 主機的主機取檔(#225;composition root 給 Demo 的 adapter,Features 不 import Demo)。
    private let demoFiles: any HostFileFetching
    /// Demo 的示範主機(#34)。
    private let demoCompanions: [DemoCompanionHost]
    /// 結束 Demo 模式時清掉 Demo 主機自己的記憶體狀態(composition root 給;Features 不 import Demo)。
    private let demoReset: (@Sendable () async -> Void)?
    let makeChannel: @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    let credentials: HostCredentials
    /// HTTPS 主機的裝置權杖、連線配對與主機連線(ADR-0010)。
    let hostService: HostServiceAccess
    private let conversationCache: any ConversationCache
    private let preferences: any HostChatPreferencesStore
    private let hostIcons: any HostIconStore
    /// 每台已存主機一份的狀態(配對,#669);成員建立時交給 `HostMember`,存檔重建成員時沿用,刪除主機才丟掉。
    private var hostStates: [UUID: HostState] = [:]
    /// 主機服務的更新提示(#198)。
    private let hostServiceUpdates: HostServiceUpdates
    /// 模型目錄的第二層(公開目錄);`nil`(UI 測試)不連網路。
    private let publicModelCatalog: (any PublicModelCatalogFetching)?
    /// 最新的主機服務版本(`checkHostServiceVersions` 從 `hostServiceUpdates.releases` 取得;取不到是 `nil`,#362)。
    private var latestHostServiceVersion: String?
    /// beta app 啟動檢查的結果(#962):已加入 beta 頻道、落後最新 beta 的主機 → 要提示的 beta 版本。
    private var betaHostServiceOffers: [UUID: String] = [:]
    /// 連線管理(#759):三種連線方式的 adapter(#563)、網路變化與回前景。
    private var connections: HostConnectionManager!
    /// 列表上每台主機的連線與 model(以主機身分)。
    private var members: [HostSelection: HostMember] = [:]
    /// 在對話來源新增的表單,依主機保存:成員重建(自動備援、改連線方式)仍在。
    private var creationForms: [HostSelection: CreationForms] = [:]
    /// Demo 主機的主機寫入同意(Demo 不持久化，行為規格 F21)。
    private let demoConsent: any HostWriteConsentStore
    /// 真主機的主機寫入同意(以主機 id 為鍵);移除主機時清除。
    private let hostConsent: any HostWriteConsentStore
    private let fileManagementSettings: any FileManagementSettingsStoring
    /// 每個聊天上次用的模式(聊天或終端機,#1193)。
    private let chatModes: any ChatModeStoring
    /// 上次開著的聊天(#1707);讀寫只經 `HostsModelLastChat.swift`。
    let lastChat: any LastChatStore
    /// 這次啟動已經把上次開著的聊天交給某個視窗了。
    var didTakeLastChat = false
    private let agentRegistrations: any AgentRegistrationStoring
    private var questionDraftsDirectory: URL?

    /// 這個聊天上次用的模式(#1193);沒有記錄是聊天。
    func chatMode(for route: ChatRoute) -> ChatPaneMode {
        chatModes.mode(hostKey: route.host.storedValue, paneID: route.paneID)
    }

    /// 切換模式時即時記下(#1193)。
    func setChatMode(_ mode: ChatPaneMode, for route: ChatRoute) {
        chatModes.setMode(mode, hostKey: route.host.storedValue, paneID: route.paneID)
    }

    /// 一台主機的提問草稿資料夾:每台主機各自一個(`pruneDrafts` 只認自己看板上的請求)。
    nonisolated static func questionDraftsFolder(_ root: URL, host id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }
    /// 推播(後台、權限、配對紀錄);`nil` 時沒有推播。
    private let pushService: PushService?
    /// 帳號頁「通知裝置」(#266);沒有推播時是 `nil`。
    public let pushDevices: PushDevicesModel?
    /// 「通知」頁的今日推播用量(#677)。
    public let pushUsage: PushUsageModel?
    /// 送出圖片的手機副本(泡泡顯示用;所有主機共用，檔名不重複)。
    private let attachmentStore: any AttachmentStore
    private let diagnostics: DiagnosticLog
    /// 診斷事件(#688):網路切換、回前景的重撥決策等記進可分享的診斷檔;組合根設定,沒設定就不記。
    public var diagnosticEvents: DiagnosticEvents = .discarding {
        didSet { connections?.diagnosticEvents = diagnosticEvents }
    }
    /// 連線方式的憑證生命週期(#1383):換新、退役舊權杖、撥號許可。撤銷的規則只在這裡與 `TokenRetirementEngine`。
    /// composition root 建立的**唯一**實例,以 initializer 傳進來、之後不換;測試要換 adapter 或執行器,在建構時給。
    @ObservationIgnored let connectionCredentials: ConnectionCredentials
    /// 畫面 model 共用的連線依賴(`HostScreens` 取它轉交,不再逐項傳)。
    @ObservationIgnored let connectionDependencies: HostConnectionDependencies
    /// 自動備援引擎(#1271):每台開了自動備援的主機一份,只在記憶體(不存檔、不同步)。
    @ObservationIgnored private var failovers: [UUID: HostFailover] = [:]
    /// 撥號事件的單一通道:所有連線的送出端只 `yield`,唯一的 `@MainActor` 消費者依序處理。
    @ObservationIgnored private let dialChannel = DialChannel()
    @ObservationIgnored private var dialConsumer: Task<Void, Never>?
    @ObservationIgnored private var dialEpochs: [ConnectionSlot: Int] = [:]
    @ObservationIgnored private var nextDialEpoch = 0
    /// 消費者處理過幾個事件(含被丟掉的);測試等它追上送出的數量。
    @ObservationIgnored package private(set) var processedDialEvents = 0
    /// 使用者手動指定「目前使用」後,下一次建立引擎從那組開始(不是優先序第一組)。
    @ObservationIgnored private var failoverStartOverrides: [UUID: ConnectionID] = [:]
    /// 備援狀態有變就加一:畫面讀 `failoverStatus(of:)` 時依賴它(引擎本身不是觀察對象)。
    private var failoverRevision = 0
    /// 等待(HTTPS 偵測 Agent 的重試間隔);測試注入。
    let sleep: Sleep

    /// - Parameters:
    ///   - conversationCache: 對話快取(所有主機共用一個存放處，key 依主機分開)。
    ///   - preferences: 釘選、靜音等本機偏好(依主機分開：同一個 session 值在不同主機是不同的聊天)。
    ///   - hostIcons: 使用者替主機選的圖示。
    ///   - selectionStore: 選取中主機的存放處。
    ///   - listMode: 列表檢視(Spaces／Agents)的存放處。
    ///   - credentials: OpenSSH 主機的祕密與這支裝置的金鑰。
    ///   - demoCompanions: Demo 的示範主機(#34);Demo 主機出現在列表時一起出現。
    ///   - diagnostics: 不給使用者看的紀錄(例如偵測到的作業系統存不進這支裝置)。
    ///   - makeChannel: 依端點、host key pin 與憑證來源建立主機通道(憑證在撥號時才讀)。
    package init(
        store: any HostStore, demoChannel: any HostChannel, demoFiles: any HostFileFetching = UnsupportedHostFileFetcher(),
        demoCompanions: [DemoCompanionHost] = [], demoReset: (@Sendable () async -> Void)? = nil,
        demoHostService: (any HostServiceTransport)? = nil,
        conversationCache: any ConversationCache = InMemoryConversationCache(),
        preferences: any HostChatPreferencesStore = InMemoryHostChatPreferencesStore(),
        hostIcons: any HostIconStore = InMemoryHostIconStore(),
        selectionStore: any HostSelectionStore = InMemoryHostSelectionStore(),
        currentHost currentHostStore: any CurrentHostStore = InMemoryCurrentHostStore(),
        chatSort chatSortStore: any ChatSortStore = InMemoryChatSortStore(),
        planUsageSelection: any PlanUsageSelectionStore = InMemoryPlanUsageSelectionStore(),
        usageDisplay: UsageDisplaySetting = UsageDisplaySetting(),
        hostPicker hostPickerStore: any HostPickerStore = InMemoryHostPickerStore(),
        demoConsent: any HostWriteConsentStore = InMemoryHostWriteConsentStore(),
        hostConsent: any HostWriteConsentStore = InMemoryHostWriteConsentStore(),
        connection: HostConnectionDependencies,
        hostServiceUpdates: HostServiceUpdates = HostServiceUpdates(store: InMemoryHostServiceUpdateStore()),
        push pushService: PushService? = nil, tailscaleCheck: TailscaleCheckModel? = nil,
        attachmentStore: any AttachmentStore = FileAttachmentStore.app(),
        skeletonRowCounts: any SkeletonRowCountStore = InMemorySkeletonRowCountStore(),
        offlineQueues: any OfflineQueueStore = InMemoryOfflineQueueStore(),
        fileManagementSettings: any FileManagementSettingsStoring = InMemoryFileManagementSettings(),
        chatModes: any ChatModeStoring = InMemoryChatModes(),
        lastChat: any LastChatStore = InMemoryLastChatStore(),
        agentRegistrations: any AgentRegistrationStoring = InMemoryAgentRegistrations(),
        questionDraftsDirectory: URL? = nil,
        diagnostics: DiagnosticLog = .system(category: "hosts"),
        publicModelCatalog: (any PublicModelCatalogFetching)? = nil, sleep: @escaping Sleep = Sleeping.task,
        deviceApprovalModels: (@MainActor (UUID) -> DeviceApprovalsModel?)? = nil,
        relayPairing: RelayPairingModel.Pair? = nil,
        answerHoldSleep: Sleep? = nil,
    ) {
        // 憑證模組由 composition root 建好傳進來(`hostService` 已換上它的撥號閘門);這裡沒有預設值、不自建、不換實例(ADR-0036)。
        self.connectionDependencies = connection
        self.connectionCredentials = connection.credentialLifecycle
        let credentials = connection.sshCredentials
        let hostService = connection.hostService
        let makeChannel = connection.makeChannel
        self.deviceApprovalModelOverride = deviceApprovalModels
        self.relayPairingOverride = relayPairing
        roster = HostRoster(store: store, hostIcons: hostIcons, companions: demoCompanions)
        self.sleep = sleep
        agentList = MergedAgentListModel(skeletonRowCounts: skeletonRowCounts)
        self.selectionStore = selectionStore
        self.currentHostStore = currentHostStore
        self.chatSortStore = chatSortStore
        self.planUsageSelection = planUsageSelection
        self.usageDisplay = usageDisplay
        self.hostPickerStore = hostPickerStore
        self.demoChannel = demoChannel
        self.demoFiles = demoFiles
        self.demoCompanions = demoCompanions
        self.demoReset = demoReset
        self.makeChannel = makeChannel
        self.credentials = credentials
        self.hostService = hostService
        self.hostServiceUpdates = hostServiceUpdates
        // 使用者關閉過的更新提示(存在這支裝置):先讀進各主機的狀態。
        hostStates = hostServiceUpdates.store.dismissedVersions().mapValues { version in
            let state = HostState()
            state.dismissUpdate(version)
            return state
        }
        self.conversationCache = conversationCache
        self.preferences = preferences
        self.hostIcons = hostIcons
        self.demoConsent = demoConsent
        self.hostConsent = hostConsent
        self.fileManagementSettings = fileManagementSettings
        self.chatModes = chatModes
        self.lastChat = lastChat
        self.agentRegistrations = agentRegistrations
        self.pushService = pushService
        pushDevices = pushService.map(PushDevicesModel.init(service:))
        pushUsage = pushService.map(PushUsageModel.init(service:))
        self.tailscaleCheck = tailscaleCheck ?? TailscaleCheckModel()
        self.attachmentStore = attachmentStore
        self.diagnostics = diagnostics
        self.publicModelCatalog = publicModelCatalog
        self.offlineQueues = HostOfflineQueues(store: offlineQueues)
        let environment = HostAdapterEnvironment(
            makeChannel: makeChannel, credentials: credentials, hostService: hostService, pushService: pushService,
            traffic: HostTrafficWiring(meter: { [weak self] in self?.trafficMeter }), diagnostics: diagnostics,
            recordOperatingSystem: { [weak self] operatingSystem, id in self?.recordOperatingSystem(operatingSystem, for: id) },
            consent: hostConsent, leftoverClearers: connection.leftoverClearers, operationTimings: { [weak self] in self?.operationTimings },
            recordHostIdentity: { [weak self] fingerprint, slot in self?.recordHostIdentity(fingerprint, at: slot) },
            eventContext: { [weak self] host, transport in
                self.map { RelayConnectionLog.context($0.diagnosticEvents, host: host, transport: transport) }
            },
            dialEvents: { [weak self] slot in self?.makeDialEventSink(for: slot) })
        connections = HostConnectionManager(
            environment: environment, demoChannel: demoChannel, demoFiles: demoFiles, demoConsent: demoConsent, agentList: agentList,
            pushService: pushService, diagnostics: diagnostics, demoHostService: demoHostService)
        self.offlineQueues.diagnosticEvents = { [weak self] in self?.diagnosticEvents ?? .discarding }
        self.offlineQueues.client = { [weak self] host in self?.member(for: host).client }
        memberEnvironment = HostMemberEnvironment(
            roster: roster, offlineQueues: self.offlineQueues, agentList: agentList,
            conversationCache: conversationCache,
            haptics: { [weak self] in self?.haptics ?? SilentHaptics() },
            answerHoldSleep: answerHoldSleep,
            attachmentStore: attachmentStore,
            trafficMeter: { [weak self] in self?.trafficMeter },
            operationTimings: { [weak self] in self?.operationTimings },
            diagnosticEvents: { [weak self] in self?.diagnosticEvents ?? .discarding },
            publicModelCatalog: publicModelCatalog,
            reviewPrompt: { [weak self] in self?.reviewPrompt },
            usageDisplay: usageDisplay,
            hostConsent: hostConsent,
            fileManagementSettings: fileManagementSettings,
            questionDrafts: { host in
                guard case .host(let id) = host else { return nil }
                return questionDraftsDirectory.map { FileQuestionDraftStore(directory: Self.questionDraftsFolder($0, host: id)) }
            })
        self.questionDraftsDirectory = questionDraftsDirectory
        rebuildMembers()
        agentList.selectHost = { [weak self] host in self?.select(host) }
        // Demo 模式中的目前主機不存:結束後要還原成進入前的(#741)。
        agentList.chatSort = chatSortStore.load()
        agentList.chatSortDidChange = { order in chatSortStore.save(order) }
        agentList.currentHostDidChange = { [weak self] host in
            guard let self, !isDemoMode else { return }
            currentHostStore.save(host)
        }
    }

    /// 成員建立畫面 model 時向清單問事情的入口(#564)。
    private var memberEnvironment: HostMemberEnvironment!

    /// 跨主機的畫面 model 工廠(#564);作用在單一主機的畫面 model 向那台主機的成員要(`HostMember+Screens.swift`)。
    public var screens: HostScreens { HostScreens(hosts: self) }

    /// Demo 主機在同意紀錄裡的主機 id。
    static let demoID = "demo"

    /// 選取中主機的推播開關(#29)。
    public var push: PushModel { member(for: selection).push }
    /// 列表上每台主機的推播開關(依列表順序;spec #261:通知按主機管理，不綁選取中主機)。
    public var hostPushes: [HostPush] {
        listedHosts.compactMap { host in
            members[host].map {
                HostPush(
                    host: host, name: name(of: host), icon: icon(of: host), support: pushSupport(of: host),
                    installsViaHostService: pushViaHostService(host), hostServiceVersion: hostServiceVersion(of: host),
                    isReadOnly: isReadOnlyDevice(on: host), model: $0.push)
            }
        }
    }
    private func isReadOnlyDevice(on host: HostSelection) -> Bool {
        guard case .host(let id) = host else { return false }
        return state(for: id).readOnly.isReadOnly
    }
    /// 列表上每台主機的新裝置核准來源(#904):有請求時由畫面最上層的提示開出核准畫面。
    public var deviceApprovalSources: [DeviceApprovalSource] {
        listedHosts.compactMap { host in
            members[host]?.deviceApprovals.map { DeviceApprovalSource(host: host, name: name(of: host), model: $0) }
        }
    }
    /// 這支裝置已開啟通知的主機名稱(依列表順序);至少一台就算步驟卡的「開啟通知」完成。
    public var notifyingHostNames: [String] {
        hostPushes.notifyingHostNames
    }
    /// 選取中主機的「You should know」註記(設定頁撤掉修改用，#23)。每台主機各自一份，寫回的同意以主機為單位記住。
    public var youShouldKnow: YouShouldKnowModel { member(for: selection).youShouldKnow }

    /// 這台主機有沒有「用量讀取開關可開、而且還沒開」(#1267):啟用了有開關的 Agent(目前只有 Antigravity)、
    /// 它的用量來源要先同意修改主機設定、而且還沒同意。用量頁空狀態只為這樣的主機給入口。
    func canTurnOnUsageReading(on host: HostSelection) -> Bool {
        guard case .host = host, enabledAgents(on: host).contains(.agy) else { return false }
        guard let write = planUsageSource(host, .agy)?.hostWrite else { return false }
        return !write.isGranted()
    }

    /// 這台主機啟用這種 Agent 的用量顯示、而且有來源。
    func hasListedPlanUsageSource(_ host: HostSelection, _ agent: AgentID) -> Bool {
        HostAgentSettings.showsUsage(of: agent, enabled: enabledAgents(on: host)) && planUsageSource(host, agent) != nil
    }

    /// 方案用量的來源(成員依自己的連線與狀態決定,見 `HostMember.planUsageSource(for:)`)。
    func planUsageSource(_ host: HostSelection, _ agent: AgentID) -> PlanUsageSource? {
        member(for: host).planUsageSource(for: agent)
    }

    /// 選取中主機的檔案管理閘門(#1134):檔案 tab 看它決定顯示檔案、需要更新主機服務、開關沒開或無法連線。
    var selectedFileManagementGate: FileManagementGate { member(for: selection).fileManagementGate }

    /// 選取中主機的檔案管理開關與同意(#1251):檔案 tab 在開關沒開時直接問,與設定頁共用同一份。
    var selectedFileManagementSwitch: FileManagementSwitchModel { member(for: selection).fileManagementSwitch }

    /// 選取中主機的總覽(沒有主機可看時是 `nil`)。
    public var overview: HostOverview? { overview(for: selection) }

    /// 設定 tab 顯示期間讓每台主機的狀態跟著動:掛上每台主機與聊天列表共用的更新來源
    /// (`AgentListModel.liveUpdates` 以 `SharedRun` 共用,同一台只跑一份、不另外輪詢),直到所在的 task 被取消。
    /// 呼叫端只在前景且設定 tab 選中時呼叫。
    public func runHostStatus() async {
        await agentList.run()
    }

    /// 設定根頁的主機清單(#851):Demo 模式只有範例主機,否則是已存的主機(依名稱排序)。
    public var settingsHostSelections: [HostSelection] {
        isDemoMode ? [.demo] : hosts.map { .host($0.id) }
    }

    /// 設定 tab 看得到這台主機(深層連結只開看得到的;Demo 模式中真實主機隱藏)。
    public func canOpenInSettings(_ id: UUID) -> Bool {
        settingsHostSelections.contains(.host(id))
    }

    /// 某台主機的總覽(#392、#851):狀態與各區塊要不要出現;主機不存在或沒有主機可看時是 `nil`。
    /// 只讀取,不改選取中主機與目前主機(在設定瀏覽另一台主機用)。
    public func overview(for selected: HostSelection) -> HostOverview? {
        if hasNoHostToShow { return nil }
        let configuration: HostConfiguration?
        if case .host(let hostID) = selected {
            guard let found = hosts.first(where: { $0.id == hostID }) else { return nil }
            configuration = effectiveConfiguration(found)
        } else {
            configuration = nil
        }
        let list = agentList.list(for: selected)
        // 空字串是「不知道」(握手時 herdr 還沒好),不顯示。
        let herdrVersion = list?.snapshot.flatMap { $0.version.isEmpty ? nil : $0.version }
        let id = configuration?.id
        let method = configuration?.connectionMethod
        let usesHostService = configuration.map(usesHostService(_:)) ?? false
        let adeStatus = member(for: selected).adeStatusModel()
        var reportedADEs: [ADEStatus]?
        if case .loaded(let ades) = adeStatus?.content { reportedADEs = ades }
        let herdrUnreadiness: HerdrUnreadiness? = switch list?.phase {
        case .herdrNotReady(let reason): reason
        case .loaded: list?.snapshot?.herdrUnreadiness
        case .loading, .failed, nil: nil
        }
        let ready: HostOverview.Status = id.map { state(for: $0).readOnly.isReadOnly } == true ? .readOnly : .online
        let status: HostOverview.Status
        var judgesTools = false
        if configuration == nil {
            status = .demo
        } else if configuration?.needsReconfirmation == true {
            status = .needsReconfirmation
        } else if let id, !state(for: id).isPaired {
            status = .needsPairing
        } else {
            switch list?.phase ?? .loading {
            case .loading: status = .connecting
            case .failed(let message): status = .offline(message: message, lastConnected: list?.updates.lastLoadedAt)
            case .herdrNotReady, .loaded:
                status = ready
                judgesTools = true
            }
        }
        let isReady = status != .needsPairing && status != .needsReconfirmation
        // SSH 主機也經橋接用主機服務(ADR-0018):已存且已確認的主機都有「主機服務」區(沒裝時提供安裝入口,A1)。
        let pairedHostService = configuration != nil && isReady
        var offlineDiagnosis: ConnectionDiagnosis?
        if case .offline = status, let error = list?.failureError {
            offlineDiagnosis = ConnectionDiagnosis(method: method, host: configuration?.ssh?.endpoint.host ?? configuration?.hostService?.hostName, error: error)
        }
        var overview = HostOverview(
            reportedADEs: reportedADEs, adesAreKnown: adeStatus?.hasConclusion ?? true, adeReadFailed: adeStatus?.lastReadFailed ?? false,
            herdrUnreadiness: herdrUnreadiness,
            sources: list?.updates.agentSources ?? [], offlineDiagnosis: offlineDiagnosis, host: selected, name: name(of: selected), icon: icon(of: selected), status: status,
            // 這支裝置的唯讀只看 `HostState`,和 herdr 好不好無關(herdr 沒好時狀態不是 `.readOnly`,#1580)。
            isReadOnlyDevice: id.map { state(for: $0).readOnly.isReadOnly } ?? false, connection: method,
            herdrVersion: herdrVersion, address: configuration.flatMap { usesHostService ? adapter(for: $0).addressDescription(of: $0) : nil },
            showsHostService: pairedHostService,
            showsLoginShell: Self.showsLoginShell(configuration, isReady: isReady, state: id.map { state(for: $0) }),
            hasHostSettings: configuration != nil && isReady,
            isSaved: configuration != nil, failoverNote: isReady ? configuration.flatMap(failoverNote(for:)) : nil,
            triedConnectionCount: configuration.flatMap { failoverStatus(of: $0.id)?.triedCount })
        if judgesTools { Self.judgeTools(&overview) }
        return overview
    }

    /// 只看主機上有沒有能用的工具(#1716):有一個能用,herdr 沒好或太舊就不擋整台主機。太舊由 `HostADEs` 判斷。
    private static func judgeTools(_ overview: inout HostOverview) {
        let ades = overview.ades
        guard !ades.hasUsableTool else { return }
        if let unreadiness = overview.herdrUnreadiness {
            overview.status = .herdrNotReady(unreadiness)
        } else if let version = overview.herdrVersion, ades.purrdrManaged?.needsUpdate == true {
            overview.status = .herdrTooOld(version: version)
        }
    }

    /// 狀態卡的備援說明(#1271);沒開自動備援、沒有任何可說的就 `nil`。
    private func failoverNote(for configuration: HostConfiguration) -> HostOverview.FailoverNote? {
        guard let status = failoverStatus(of: configuration.id) else { return nil }
        func name(_ id: ConnectionID) -> String {
            guard let entry = configuration.connections.first(where: { $0.id == id }) else { return "" }
            let plain = entry.connection.method.plainName
            // 兩組白話名稱相同(例如兩組都是 HTTPS)時加上位址,說明才分得出是哪一組。
            guard configuration.connections.filter({ $0.connection.method.plainName == plain }).count > 1 else { return plain }
            let address = entry.connection.ssh?.endpoint.host ?? entry.connection.hostService?.url.host ?? ""
            return address.isEmpty ? plain : "\(plain) (\(address))"
        }
        var notices: [String] = []
        for (id, reason) in status.skipped.sorted(by: { $0.key.rawValue.uuidString < $1.key.rawValue.uuidString }) {
            switch reason {
            case .relayLimit:
                notices.append(String(localized: "Relay Mode can’t be used right now (today’s limit or the device limit is reached), so Purrdr skipped it."))
            case .identityMismatch:
                notices.append(String(localized: "\(name(id)) may not be the same host, so Purrdr won’t use it."))
            case .needsPairing:
                notices.append(String(localized: "\(name(id)) isn’t set up on this device yet, so Purrdr skipped it."))
            }
        }
        if status.noneAvailable { notices.append(String(localized: "None of your connection methods can be used right now.")) }
        let kind: HostOverview.FailoverNote.Kind? = status.isFailedOver ? .failedOver : (status.isManualChoice ? .manual : nil)
        guard kind != nil || !notices.isEmpty else { return nil }
        return HostOverview.FailoverNote(kind: kind, currentName: name(status.activeID), preferredName: name(status.preferredID), notices: notices)
    }

    /// 登入 Shell 的主機挑選鈕列得出這台主機(檔案的挑選鈕仍只看 SSH):SSH 主機,或 HTTPS 主機且主機服務沒有被確認缺少 `login_shell`
    /// (還沒讀到能力時先列出,不依賴開過主機詳細頁;真的沒有時開啟會說明);唯讀裝置不列(與主機詳細頁一致)。
    func offersLoginShell(_ host: HostConfiguration) -> Bool {
        // 中繼主機不支援登入 Shell(終端機資料量大、也不屬中繼的用途),不論主機宣告什麼都不列。
        if host.connectionMethod == .relay { return false }
        let state = state(for: host.id)
        if state.readOnly.isReadOnly { return false }
        return host.supportsLoginShell || state.hasLoginShell != false
    }

    /// 登入 Shell 入口:SSH 主機,或 HTTPS 主機且主機服務有 `login_shell`;唯讀裝置也有入口(畫面停用並說明,#1110);範例主機有(`configuration` 為 `nil`)。
    /// 檔案 tab 與「⋯」選單的判斷是另一回事,仍只看 `supportsLoginShell`(SSH)。
    static func showsLoginShell(_ configuration: HostConfiguration?, isReady: Bool, state: HostState?) -> Bool {
        guard isReady else { return false }
        guard let configuration else { return true }
        // 中繼主機一律沒有登入 Shell 入口(#1112)。
        if configuration.connectionMethod == .relay { return false }
        // 唯讀裝置也列出入口(#1110):主機詳細頁顯示它不能開的白話說明,不是整個藏起來。
        if configuration.supportsLoginShell { return true }
        return state?.hasLoginShell == true
    }

    /// 讀某台 HTTPS 主機(預設選取中主機)的唯讀狀態與主機服務版本(主機詳細頁出現時);連不上的略過。
    public func refreshOverviewFacts(for target: HostSelection? = nil) async {
        // 設定 tab 出現時(列表多半已讀到快照),補上還沒設定過的主機的 Agent 設定(#477)。
        for host in hosts where host.enabledAgents == nil { await initializeAgentSettings(for: host.id, isNewHost: false) }
        let targetHost: HostConfiguration?
        if case .host(let targetID) = target ?? selection { targetHost = hosts.first { $0.id == targetID }.map(effectiveConfiguration) } else { targetHost = nil }
        guard let host = targetHost, canConnect(host),
            let connection = hostStatusConnection(for: host.id)
        else { return }
        if let readOnly = try? await connection.isReadOnlyDevice() {
            ensureState(for: host.id).readOnly.replace(isReadOnly: readOnly)
        }
        if let version = try? await connection.hostServiceVersion() { ensureState(for: host.id).setHostServiceVersion(version) }
        // HTTPS 主機的登入 Shell 入口看主機服務有沒有 login_shell(SSH 主機一直有入口)。
        if host.ssh == nil, host.connectionMethod != .relay, let hosting = connection as? any LoginShellHosting, let supported = try? await hosting.supportsLoginShell() {
            ensureState(for: host.id).setHasLoginShell(supported)
        }
    }

    /// 立刻重讀這台主機的清單(herdr 更新完之後版本在清單裡)。
    package func rereadSnapshot(of hostID: UUID) async {
        await agentList.list(for: .host(hostID))?.updates.load()
    }

    /// 下拉重新整理:herdr 太舊時重讀清單(使用者在主機上照指令更新之後,畫面請他下拉)。
    package func rereadIfHerdrOutdated(_ overview: HostOverview) async {
        guard overview.herdrNeedsUpdate, case .host(let id) = overview.host else { return }
        await rereadSnapshot(of: id)
    }

    /// 沒有任何主機可看(沒有已存主機、也還沒進入範例主機):檔案 tab 顯示空狀態。
    public var hasNoHostToShow: Bool { hosts.isEmpty && !isDemoMode }

    /// 這台主機能不能在既有 Workspace 新增聊天(列長按選單的「在此新增聊天」)。
    /// 也是新增聊天能不能選既有 Workspace 的條件。HTTPS 主機要主機服務 0.15.0 起(`tab.create`);
    /// 已知版本不足時不提供,還不知道版本(還沒連上)時先提供,送出時版本不足會說明要更新主機服務。
    public func supportsNewChatInWorkspace(_ host: HostSelection) -> Bool {
        member(for: host).supportsNewChatInWorkspace
    }

    /// 已啟用的範例主機(#394)加上符合條件的已存主機(主機挑選鈕與方案用量的主機選單)。
    func hostOptions(_ isIncluded: (HostConfiguration) -> Bool) -> [HostOption] {
        // Demo 模式只有範例主機;真實主機全部隱藏(#741)。
        if isDemoMode { return [HostOption(id: .demo, name: name(of: .demo))] }
        return hosts.filter(isIncluded).map {
            HostOption(id: .host($0.id), name: $0.name, icon: icon(for: $0.id), needsReconfirmation: $0.needsReconfirmation)
        }
    }

    /// 新對話開始後：重讀列表，回傳那台主機上新 workspace 的 root pane 的聊天(行為規格 F3.2 第 5 步),由呼叫端交給導覽 model 開啟。
    public func startedChat(_ workspace: CreatedWorkspace, on host: HostSelection) async -> ChatRoute {
        await agentList.load()
        return ChatRoute(host: host, paneID: workspace.rootPaneID)
    }

    /// 某台主機的對話快取(key 加上主機身分)。
    public func conversationCache(for selection: HostSelection) -> any ConversationCache {
        HostScopedConversationCache(base: conversationCache, scope: selection.storedValue)
    }

    /// 背景預讀(#663):連上主機後把列表前幾個聊天讀進快取。行動網路不預讀、前景正在看的主機不預讀。
    @ObservationIgnored private var conversationPrefetcher: ConversationPrefetcher?

    /// 把這些聊天的快取讀進記憶體層(Agent 列表顯示時呼叫),打開時同步還原。
    /// `readsTranscripts`(列表在前景時):再把還沒有新快取的聊天從主機讀進來(`ConversationPrefetcher`,數量與網路有上限)。
    public func prefetchConversations(_ routes: [ChatRoute], readsTranscripts: Bool = false) async {
        for route in routes where !Task.isCancelled {
            _ = await conversationCache(for: route.host).load(chatKey: route.paneID)
        }
        guard readsTranscripts, !Task.isCancelled else { return }
        let prefetcher = conversationPrefetcher ?? ConversationPrefetcher(
            isCellular: { [weak self] in self?.trafficMeter?.currentNetwork == .cellular },
            isBlocked: { [weak self] route in self?.agentList.visibleChats.contains { $0.host == route.host } ?? true },
            read: { [weak self] candidate in await self?.prefetchTranscript(candidate) ?? false })
        conversationPrefetcher = prefetcher
        let candidates = routes.compactMap { route -> ConversationPrefetcher.Candidate? in
            guard let agent = members[route.host]?.list.updates.snapshot?.agents.first(where: { $0.paneID == route.paneID }),
                  let target = agent.transcriptTarget else { return nil }
            return ConversationPrefetcher.Candidate(route: route, target: target, signature: "\(target.key.stamp)|\(agent.status)")
        }
        await prefetcher.prefetch(candidates)
    }

    /// 點進聊天與背景預讀的讀取限額(#656):依這支裝置目前的網路類型(與流量計量同一個來源);還不知道時用保守值。
    package func transcriptReadLimits() -> TranscriptReadLimits {
        TranscriptReadLimits.limits(for: trafficMeter?.currentNetwork)
    }

    private func prefetchTranscript(_ candidate: ConversationPrefetcher.Candidate) async -> Bool {
        guard let member = members[candidate.route.host] else { return false }
        return await ConversationPrefetcher.read(
            candidate, reader: member.transcripts, cache: conversationCache(for: candidate.route.host), limits: transcriptReadLimits())
    }

    public var rows: [HostRow] {
        hosts.map { stored in
            // 備援中時看實際在用的那組(副標、更新指令);存下的設定不變。
            let host = effectiveConfiguration(stored)
            let update = hostServiceUpdate(for: host.id)
            let subtitle = adapter(for: host).addressDescription(of: host)
            return HostRow(
                id: host.id, title: host.name, subtitle: subtitle, session: host.ssh?.herdr.session,
                isSelected: selection == .host(host.id), icon: icon(for: host.id), needsPairing: !state(for: host.id).isPaired, needsReconfirmation: host.needsReconfirmation,
                hostServiceVersion: state(for: host.id).hostServiceVersion, hostServiceUpdate: update,
                // SSH 主機走 app 內更新與安裝流程(ADR-0018、#779),不叫使用者貼指令。
                hostServiceUpdateCommands: host.ssh != nil ? nil : update.flatMap { _ in state(for: host.id).hostServiceVersion.map(HostServiceUpdates.commands(installed:)) })
        }
    }

    /// 讀每台已配對主機(HTTPS,以及經 SSH 橋接的 SSH 主機)的主機服務版本(主機清單出現時;已連線的主機不多花一個請求)與最新版本。連不上的略過;
    /// 沒有可連線的主機時不查最新版本。最新版本這次取不到時沿用上次取到的。
    public func checkHostServiceVersions() async {
        await refreshHostServiceIDs()
        let targets = hosts.compactMap { host -> (UUID, any HostConnection)? in
            guard canConnect(host), let connection = hostStatusConnection(for: host.id) else { return nil }
            return (host.id, connection)
        }
        guard !targets.isEmpty else { return }
        // 與讀主機版本同時查：GitHub 慢或被擋時不拖住主機版本(推播區塊也靠它判斷功能)。
        async let latest = hostServiceUpdates.releases.latestVersion()
        for (id, connection) in targets {
            if let version = try? await connection.hostServiceVersion() { ensureState(for: id).setHostServiceVersion(version) }
        }
        if let latest = await latest { latestHostServiceVersion = latest }
        await checkBetaHostServices(targets)
    }

    /// beta app 啟動時(#962):已加入 beta 頻道的主機,拿最新 beta 比較已安裝版本。正式環境不做;任何一步取不到就不提示。
    private func checkBetaHostServices(_ targets: [(UUID, any HostConnection)]) async {
        guard BetaHostServiceCheck.shouldCheck(app: appEnvironment) else { return }
        guard let latestBeta = await hostServiceUpdates.releases.latestVersion(channel: .beta) else { return }
        var offers: [UUID: String] = [:]
        for (id, connection) in targets {
            guard let managing = connection as? any HostConnection & HostServiceManaging,
                let status = try? await managing.hostServiceUpdateStatus()
            else { continue }
            let offered = BetaHostServiceCheck.offeredVersion(
                installed: status.installedVersion, channel: status.channel, latestBeta: latestBeta)
            if let offered { offers[id] = offered }
        }
        betaHostServiceOffers = offers
    }

    /// 這個 app 是 beta 還是正式版(#883):主機頁的更新頻道列依它決定有沒有「加入 beta」。
    public var appEnvironment: AppEnvironment { hostServiceUpdates.appEnvironment }

    /// 主機編輯頁的主機服務與已配對裝置區塊(#290、#291)用的連線：已存且已確認的主機(HTTPS 與 SSH 橋接)才有。
    public func hostStatusConnection(for id: UUID) -> (any HostConnection)? {
        guard let stored = hosts.first(where: { $0.id == id }), canConnect(stored) else { return nil }
        let host = effectiveConfiguration(stored)
        if host.ssh != nil { return connections.ssh.hostStatusConnection(for: host) }
        return connections.https.connection(for: host)
    }

    /// 裝置權杖被主機撤銷後的「重新連線」(B2,SSH 主機):清掉舊權杖,下次連線經 SSH 的 `ssh-pair` 換新的。
    /// 撤銷是使用者在主機上的決定,所以只由明確的按鈕觸發,不自動重換。
    public func resetHostServicePairing(for id: UUID) {
        guard let host = hosts.first(where: { $0.id == id }), host.ssh != nil else { return }
        try? hostService.tokens.setDeviceToken(nil, for: host)
    }

    /// 這台舊主機要不要自動跳出更新詢問(#779):只問一次,之後使用者從主機首頁自行再開。
    public func shouldAutoPromptHostServiceUpgrade(for id: UUID, needsUpgrade: Bool) -> Bool {
        hostServiceUpdates.upgradePrompts.shouldAutoPrompt(host: id, needsUpgrade: needsUpgrade)
    }

    /// 記下這台主機已問過更新(不論使用者怎麼回答)。
    public func markHostServiceUpgradePrompted(_ id: UUID) {
        hostServiceUpdates.upgradePrompts.markPrompted(id)
    }

    /// 這台主機目前正在工作的 Agent 數(用已讀到的列表,不多送請求);更新前同意畫面先告知。
    public func workingAgentCount(on id: UUID) -> Int {
        HostServiceUpgradeNotice.workingAgentCount(in: member(for: .host(id)).list.snapshot?.agents ?? [])
    }

    /// 在主機上手動更新的說明:有新版,或主機低於最低版本時才有;SSH 主機走 app 內安裝流程,沒有。
    func hostServiceUpdateInstructions(for id: UUID, content: HostServiceStatusModel.Content) -> HostServiceUpdateInstructions? {
        guard let stored = hosts.first(where: { $0.id == id }), effectiveConfiguration(stored).ssh == nil else { return nil }
        let row = rows.first { $0.id == id }
        let installed: String?
        switch content {
        case .outdated(let status): installed = status.installedVersion
        case .needsNewerHostService(let version): installed = version
        case .loading, .loaded, .notInstalled, .notInstalledCopy, .failed:
            guard let version = row?.hostServiceUpdate, let commands = row?.hostServiceUpdateCommands else { return nil }
            return HostServiceUpdateInstructions(version: version, commands: commands, isRequired: false)
        }
        return HostServiceUpdateInstructions(
            version: row?.hostServiceUpdate ?? HostServiceRequirement.minimumVersion.description,
            commands: HostServiceUpdates.commands(installed: installed ?? row?.hostServiceVersion ?? "0.0.0"), isRequired: true)
    }

    /// 從 app 更新成功、已重新連線:記下新版本,讀不到的列表立刻重讀,這台主機恢復正常使用。
    func hostServiceDidUpdate(_ id: UUID, to version: String) async {
        // 重啟期間列表的重連已在退避,不等它到期。
        agentList.list(for: .host(id))?.retryNow()
        await refreshOverviewFacts(for: .host(id))
        ensureState(for: id).setHostServiceVersion(version)
        // 更新前算出的 beta 提示已經過時;下次檢查會重算。
        betaHostServiceOffers[id] = nil
    }

    /// 不再提示這台主機更新到目前提示的版本(有更新的 Release 時再提示)。
    public func dismissHostServiceUpdate(for id: UUID) {
        guard let offered = hostServiceUpdate(for: id) else { return }
        ensureState(for: id).dismissUpdate(offered)
        hostServiceUpdates.store.setDismissedVersion(offered, for: id)
    }

    private func hostServiceUpdate(for id: UUID) -> String? {
        if let beta = betaHostServiceOffers[id], state(for: id).dismissedUpdate != beta { return beta }
        guard let installed = state(for: id).hostServiceVersion,
            let offered = HostServiceUpdates.offeredVersion(installed: installed, latest: latestHostServiceVersion),
            state(for: id).dismissedUpdate != offered
        else { return nil }
        return offered
    }

    /// 列表上的主機 id:已存主機，加上 Demo 出現時的示範主機(#34)。新視窗以它判斷主機還在不在。
    public var listedHostIDs: [UUID] {
        isDemoMode ? demoCompanions.map(\.id) : hosts.map(\.id)
    }

    /// 選取中的主機(Demo 時為 `nil`)。
    public var selectedHost: HostConfiguration? {
        guard case .host(let id) = selection else { return nil }
        return hosts.first { $0.id == id }
    }

    /// 主機的顯示名稱(Demo 主機是「Demo」)。
    public func name(of host: HostSelection) -> String {
        roster.name(of: host)
    }

    /// 主機的圖示;沒選過是預設圖示。
    public func icon(for id: UUID) -> HostIcon {
        roster.icon(for: id)
    }

    /// 把每台主機的名稱與圖示交給推播服務,同步到後台的推播配對(ADR-0016、#706)。
    private func publishPushProfiles() {
        pushService?.updateHostProfiles(Dictionary(
            hosts.map { ($0.id.uuidString, PushHostProfile(name: $0.name, icon: roster.icon(for: $0.id))) },
            uniquingKeysWith: { first, _ in first }))
    }

    /// 選取中主機的圖示(主機鈕用)。
    public var selectionIcon: HostIcon { icon(of: selection) }

    /// 替主機選圖示：列表與主機鈕立刻改用它;改了已存主機的圖示時記成修改(主機同步上傳，#243)。
    public func setIcon(_ icon: HostIcon, for id: UUID) {
        let changed = roster.setIcon(icon, for: id)
        if changed {
            changeRecorder?.hostSaved(id)
            publishPushProfiles()
        }
        rebuildMembers()
    }

    /// 主機清單讀過了(畫面在這之前顯示系統進度指示,不顯示「沒有主機」的空狀態,#590)。
    public private(set) var isLoaded = false

    /// 載入時替還沒有 Agent 設定的主機背景補初始化(#477)。測試要自己呼叫 `initializeAgentSettings` 時關掉,免得與它搶先寫入。
    package var migratesAgentSettingsOnLoad = true

    /// 從儲存讀主機清單，選回上次選取的主機。
    public func load() {
        finishLoad(Result { try sortedHosts() })
    }

    /// 冷啟動用(#590):Keychain 在背景讀,第一個 frame 不等它;讀完才套用並設 `isLoaded`。
    public func loadInBackground() async {
        guard !isLoaded else { return }
        let result: Result<[HostConfiguration], any Error>
        do {
            result = .success(try await store.loadHostsInBackground().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        } catch {
            result = .failure(error)
        }
        guard !isLoaded else { return }
        finishLoad(result)
    }

    private func finishLoad(_ result: Result<[HostConfiguration], any Error>) {
        switch result {
        case .success(let loaded):
            hosts = loaded
            refreshPairing()
            loadError = nil
        case .failure(let error):
            loadError = DisplayedError(
                String(localized: "Couldn’t read saved hosts on this device. \(error.localizedDescription)"), error: error)
        }
        select(validSelection(selectionStore.load()))
        // 存的目前主機已不在列表上(刪除或同步移除)就維持所有主機。
        if let stored = currentHostStore.load(), agentList.hostLabel(of: stored) != nil { agentList.currentHost = stored }
        // 舊版 app 存的主機還沒有 Agent 設定:連得上時補初始化(#477)。
        for host in hosts where host.enabledAgents == nil && migratesAgentSettingsOnLoad {
            Task { await initializeAgentSettings(for: host.id, isNewHost: false) }
        }
        isLoaded = true
    }

    /// 選取主機並存起來。只改新聊天開在哪裡、列表排序與主機名標示、推播設定讀哪台;
    /// 不關閉、不重建任何連線(#39)。
    public func select(_ selection: HostSelection) {
        if case .host(let id) = selection, !hosts.contains(where: { $0.id == id }) { return }
        // Demo 模式中只能是範例主機,也不存進本機(結束後要還原)。
        if isDemoMode {
            self.selection = .demo
            rebuildMembers()
            return
        }
        self.selection = selection
        selectionStore.save(selection)
        rebuildMembers()
    }

    /// 新增或編輯主機並儲存後：重讀清單並選取它。設定改了，那台主機的連線一律關閉重建。
    /// `selectingHost` 為 `false` 時不改選取中主機(在設定瀏覽另一台主機時儲存連線設定)。
    /// - Parameter replacing: 這次存檔之前的設定。呼叫端已經先把新設定放進 `hosts`(例如憑證換新要與存檔一起同步記憶體)時帶它,
    ///   切換探測與診斷才比得到「連線方式改變了」;沒帶就取 `hosts` 裡現有的。
    public func didSave(_ host: HostConfiguration, selectingHost: Bool = true, replacing previous: HostConfiguration? = nil) {
        // Demo 模式中新增自己的主機:結束 Demo 模式,新主機才看得到(Demo 中真實主機一律隱藏,#741)。
        if isDemoMode { exitDemoMode() }
        let isNewHost = previous == nil && !hosts.contains { $0.id == host.id }
        let previousHost = previous ?? hosts.first { $0.id == host.id }
        recordRelaySave(of: host, previous: previousHost)
        changeRecorder?.hostSaved(host.id)
        hosts = (try? sortedHosts()) ?? hosts
        refreshPairing()
        let oldAlive = connections.aliveMilliseconds(of: host.id)
        // 存檔後重新建立連線:備援引擎從頭來(手動指定目前使用時由 `failoverStartOverrides` 決定起點)。
        failovers[host.id] = nil
        let closing = connections.drop(host.id).compactMap { $0 }
        let closed: Task<Void, Never>? = closing.isEmpty ? nil : Task { for task in closing { await task.value } }
        members[.host(host.id)] = nil
        if selectingHost { select(.host(host.id)) } else { rebuildMembers() }
        probeAfterSwitch(of: host, from: previousHost, closed: closed, oldAliveMilliseconds: oldAlive)
        // 新增主機:偵測有哪些 Agent 並預先打開(#477);改設定的既有主機沒設定過才補初始化。
        Task { await initializeAgentSettings(for: host.id, isNewHost: isNewHost) }
        // 存好就讀主機 ID、同一台電腦就問要不要合併(#780):引導推在設定的堆疊裡(#848),清單不會在存檔後重新出現。
        Task { await refreshHostServiceIDs() }
    }

    /// 診斷(#1211):中繼主機的連線狀態轉換、連線中超過 15 秒、被吞掉的失敗(只記固定代碼與毫秒)。
    private func attachRelayDiagnostics(to member: HostMember, host: HostSelection) {
        guard case .host(let id) = host, let configuration = hosts.first(where: { $0.id == id }) else { return }
        let label = Self.diagnosticLabel(of: configuration)
        let transport = Self.transportCode(of: configuration).rawValue
        member.list.updates.diagnosticsObserver = { [weak self] event in
            guard let self else { return }
            let code: String
            var reason: String?
            var value: Int?
            switch event {
            case .phase(let to, let after): (code, reason, value) = ("host_status", to, after)
            case .connectingStuck(let elapsed): (code, value) = ("connecting_stuck", elapsed)
            case .failureSwallowed(let why): (code, reason) = ("failure_swallowed", why)
            }
            diagnosticEvents.record(.relay(host: label, code: code, stage: nil, reason: reason, wire: nil, value: value, fields: ["transport": transport]))
        }
    }

    // MARK: - 診斷

    /// 診斷用的傳輸代碼(固定):中繼、HTTPS、SSH。
    static func transportCode(of configuration: HostConfiguration) -> RelayTransportKind {
        switch configuration.connection {
        case .relay: .relay
        case .https: .https
        case .tailscaleSSH, .openSSH: .ssh
        }
    }

    /// 中繼主機以配對雜湊、其他以主機 id 當識別(只換成匿名序號,不寫進記錄)。
    static func diagnosticLabel(of configuration: HostConfiguration) -> String {
        if case .relay(let address) = configuration.connection { return address.keyHash }
        return configuration.id.uuidString
    }

    /// 切換連線方式後主動探測新連線的期限(#1211):不等下一次輪詢。
    public static let switchProbeDeadline: Duration = .seconds(20)

    /// 測試接點(正式程式不讀):最近一次 `connection_switched` 的記錄工作,測試 `await` 它、不輪詢也不睡。
    /// 保留的理由:這是 model 自己的 fire-and-forget 工作(等舊連線關閉後才記事件),沒有可注入的 executor 或 recorder 能代為觀察
    /// 「何時記完」(`DiagnosticEvents` 只有 flush,不知道還有沒有待記的工作)。
    @ObservationIgnored package private(set) var switchRecord: Task<Void, Never>?

    /// 最近一次切換連線方式後的探測結果(主機 id → 結果);失敗附白話原因。不自動換回舊連線。
    public private(set) var connectionProbes: [UUID: ConnectionProbeResult] = [:]

    /// 儲存的連線方式改了:記 `connection_switched`、立刻對新連線做一次有期限的探測(`probe_*`),結果寫入 `connectionProbes`,
    /// 並讓列表立刻重連(不等退避)。舊連線已由 `dropChannel` 永久關閉。
    private func probeAfterSwitch(of host: HostConfiguration, from previous: HostConfiguration?, closed: Task<Void, Never>?, oldAliveMilliseconds: Int?) {
        guard let previous, previous.connection != host.connection else { return }
        let id = host.id
        let label = Self.diagnosticLabel(of: host)
        let to = Self.transportCode(of: host).rawValue
        let from = Self.transportCode(of: previous).rawValue
        let events = diagnosticEvents
        let recorded = Task { @MainActor in
            await closed?.value
            events.record(.relay(
                host: label, code: "connection_switched", stage: nil, reason: nil, wire: nil, value: nil,
                fields: ["from": from, "to": to, "old_closed": 1, "old_alive_ms": oldAliveMilliseconds ?? -1, "transport": to]))
        }
        switchRecord = recorded
        Task { @MainActor [weak self] in
            await recorded.value
            guard let self, let connection = self.hostStatusConnection(for: id) else { return }
            events.record(.relay(host: label, code: "probe_started", stage: nil, reason: nil, wire: nil, value: nil, fields: ["transport": to]))
            let clock = ContinuousClock()
            let start = clock.now
            do {
                _ = try await HostCommandDeadline.run(Self.switchProbeDeadline, includesOpening: true, sleep: Sleeping.task) {
                    try await connection.hostServiceVersion()
                }
                self.connectionProbes[id] = .connected
                events.record(.relay(
                    host: label, code: "probe_ok", stage: nil, reason: nil, wire: nil, value: Int((clock.now - start) / .milliseconds(1)),
                    fields: ["transport": to]))
            } catch {
                let reason = RelayDiagnosticsContext.reason(of: error)
                let displayed = DisplayedError(error: error, connection: host.connection.method, authentication: nil)
                self.connectionProbes[id] = .failed(displayed)
                events.record(.relay(
                    host: label, code: "probe_failed", stage: nil, reason: reason, wire: nil, value: Int((clock.now - start) / .milliseconds(1)),
                    fields: ["transport": to]))
            }
            self.agentList.retryNow()
        }
    }

    /// 診斷(#1211):儲存主機時,連線方式變成中繼、或離開中繼(切到別的連線方式)各記一筆;只記連線方式,不記位址。
    private func recordRelaySave(of host: HostConfiguration, previous: HostConfiguration?) {
        let isRelay = host.connectionMethod == .relay
        let wasRelay = previous?.connectionMethod == .relay
        if isRelay {
            recordRelay("host_saved", host: host, reason: previous == nil ? "new" : (wasRelay ? "edited" : "switched_to_relay"))
        } else if wasRelay, let previous {
            recordRelay("left_relay", host: previous, reason: "method_changed")
        }
    }

    private func recordRelay(_ code: String, host: HostConfiguration, reason: String? = nil, fields: [String: Int] = [:]) {
        var label = host.id.uuidString
        if case .relay(let address) = host.connection { label = address.keyHash }
        diagnosticEvents.record(.relay(host: label, code: code, stage: nil, reason: reason, wire: nil, value: nil, fields: fields))
    }

    // MARK: - 主機的 Agent 設定(#477)

    /// 這台主機啟用的 Agent(`HostAgentSettings`):還沒設定過的主機沿用升級前的行為;範例主機全開。
    public func enabledAgents(on host: HostSelection) -> Set<AgentID> {
        roster.enabledAgents(on: host)
    }

    /// 存這台主機啟用的 Agent。只存在這支裝置:不算主機的修改(不同步),也不重建連線。
    public func setEnabledAgents(_ agents: Set<AgentID>, for id: UUID) {
        roster.setEnabledAgents(agents, for: id)
        // 名冊已重讀;名稱與圖示沒變,推播側不必更新。
    }

    /// 主機上有哪些 Agent;連不上時丟出錯誤(見 `HostMember.detectAgents()`)。
    func detectAgents(on id: UUID) async throws -> Set<AgentID> {
        guard roster.isSaved(id) else { return [] }
        return try await member(for: .host(id)).detectAgents()
    }

    /// 還沒設定過的主機補上 Agent 設定:新增的以偵測結果預先打開,既有的(舊版 app 存的)沿用目前顯示用量的 Agent 再加偵測結果。
    /// 偵測不到(主機離線)就不寫,維持沒設定過、下次再試;設定過的不覆蓋。
    public func initializeAgentSettings(for id: UUID, isNewHost: Bool) async {
        guard let host = hosts.first(where: { $0.id == id }), host.enabledAgents == nil,
            let detected = try? await detectAgents(on: id),
            // 偵測期間使用者可能已經手動設定過。
            hosts.first(where: { $0.id == id })?.enabledAgents == nil
        else { return }
        setEnabledAgents(isNewHost ? HostAgentSettings.initial(detected: detected) : HostAgentSettings.migrated(detected: detected), for: id)
    }

    /// 重新命名：只改名稱，連線與選取不變。
    public func rename(_ id: UUID, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw HostManagementError.emptyName }
        guard var host = hosts.first(where: { $0.id == id }) else { throw HostManagementError.notFound }
        host.name = name
        try store.save(host)
        changeRecorder?.hostSaved(id)
        hosts = (try? sortedHosts()) ?? hosts
        rebuildMembers()
    }

    /// 刪除主機(主機清單先跟使用者確認，#235):先刪這台主機的祕密(刪不掉就整個停下，避免留下孤兒祕密，行為規格 §8.1),
    /// 再刪掉此裝置上的設定與 host key pin、清除這台主機的所有主機寫入同意(行為規格 F18)、關閉連線，
    /// 清掉對話快取、釘選／靜音、草稿與圖示。推播配對則不等待地從主機上刪掉並撤銷(行為規格 F14)。
    /// 刪的是選取中主機時，改選第一台剩下的主機(沒有就選 Demo 主機)並存起來。
    /// `removingHostService` 為 true 時先經 SSH 還原主機上的主機服務(#885):連不上或失敗不擋刪除,結果是 `.hostServiceKept`。
    @discardableResult
    public func delete(_ id: UUID, removingHostService: Bool = false) async throws -> HostDeletionOutcome {
        var outcome = HostDeletionOutcome.removed(hostServiceRemoved: false)
        if removingHostService, let host = hosts.first(where: { $0.id == id }), let installer = hostServiceInstaller(for: host) {
            do {
                try await installer.uninstall()
                outcome = .removed(hostServiceRemoved: true)
            } catch {
                outcome = .hostServiceKept
            }
        }
        try await remove(id)
        changeRecorder?.hostDeleted(id)
        return outcome
    }

    /// 這台主機能從 app 移除主機服務(有 SSH 安裝器)。
    func offersHostServiceRemoval(for id: UUID) -> Bool {
        hosts.first { $0.id == id }.flatMap { hostServiceInstaller(for: $0) } != nil
    }

    /// 套用主機同步的結果(別台裝置的新增、修改、刪除)。不通知 `changeRecorder`(不是這支裝置的修改)。
    /// 連線相關的欄位(位址、連線方式、host key 指紋)改了就關掉那台的連線;選取中主機被刪掉時改選第一台。
    public func applySynced(_ outcome: HostSyncOutcome) async throws {
        var reselect = false
        for host in outcome.saves {
            let previous = hosts.first { $0.id == host.id }
            try store.save(host)
            if let previous, previous.connection != host.connection {
                dropChannel(of: host.id)
                members[.host(host.id)] = nil
                reselect = reselect || selection == .host(host.id)
            }
        }
        // 不認得的值(較新版 app 加的圖示)沿用這支裝置的;要在重讀清單前存好，清單重讀時會一起讀圖示。
        for (id, stored) in outcome.icons {
            if let icon = HostIcon(stored: stored) { hostIcons.setIcon(icon, for: id) }
        }
        hosts = (try? sortedHosts()) ?? hosts
        for id in outcome.deletions {
            try await remove(id)
        }
        refreshPairing()
        if reselect { select(validSelection(selection)) } else { rebuildMembers() }
    }

    /// - Parameter cleansUpHost: `false` 時不動主機上的東西(不撤銷推播配對、不還原裝置金鑰):合併時被併入的主機，主機上的設定還在用。
    private func remove(_ id: UUID, cleansUpHost: Bool = true) async throws {
        connectionAdditions.hostRemoved(id)
        let removed = hosts.first { $0.id == id }
        // 診斷(#1211):刪中繼主機。app 金鑰留給 adapter 在主機這一端收尾後清掉(連線要用);不收尾時立刻清。
        if let removed, removed.connectionMethod == .relay {
            recordRelay("host_removed", host: removed, fields: ["cleans_up": cleansUpHost ? 1 : 0])
            if !cleansUpHost { try? hostService.relayAppKeys.setAppKey(nil, for: id) }
        }
        // 刪配對要再連一次主機：祕密刪掉前先讀出來，給刪配對用的連線。
        let secret = try? credentials.secrets.secret(for: id)
        // 祕密刪不掉就不刪主機(避免留下找不到主人的祕密);主機設定先於權杖刪:刪不掉時主機還在,權杖也要還在。
        try credentials.secrets.setSecret(nil, for: id)
        try store.delete(id)
        // 整台刪除(#1383):每一組(含目前使用)的權杖都經 `ConnectionCredentials` 退役——同一條路徑、同一個期限(20 秒)、失敗標孤兒;
        // 目前使用那組的撤銷連線順便做主機端的清理(推播配對、還原公鑰),同一條臨時連線。共用的同一把權杖只撤銷一次。
        // 還沒重新確認的主機不再連線:不對它(可能是被改掉的位址)送出密碼、私鑰或權杖(#572),每一組一律標孤兒。
        // 合併被併入的主機(`cleansUpHost == false`)只清本機的鍵:主機上的設定還在用。
        if let removed {
            if cleansUpHost {
                let cleanup = removed.needsReconfirmation
                    ? nil : HostCleanup(restoresDeviceKey: hostConsent.isGranted(HostWriteFeatureID.authorizedKey, host: id.uuidString))
                let retirements = connectionCredentials.retire(.hostRemoved(removed, secret: secret, cleanup: cleanup))
                removalSettlement = Task {
                    for retirement in retirements {
                        _ = await retirement.outcome
                        if let left = retirement.deviceKeyLeftBehind { deviceKeyLeftBehind = left }
                    }
                }
            } else {
                for entry in removed.connections { try? hostService.tokens.setDeviceToken(nil, for: id, connection: entry.id) }
            }
        }
        await forgetLocalData(of: id, removed: removed)
    }

    /// I11 的驗證用:這台主機在記憶體裡是否還有狀態(備援、探測、測試版提示、孤兒標記)。只給 `HostRemovalForgetsEverythingTests` 用,
    /// 因為這些字典都是 private、沒有別的觀察點;其餘本機存放(Keychain、UserDefaults、記憶體 store)可直接在注入的 store 上查。
    package func hasInMemoryState(for id: UUID) -> Bool {
        failovers[id] != nil || failoverStartOverrides[id] != nil || connectionProbes[id] != nil || betaHostServiceOffers[id] != nil
            || hostStates[id] != nil || possibleOrphanDevices.contains(id)
    }

    /// **刪除主機時本機資料的唯一清除處**(I11):以主機 id 為鍵的本機存放(權杖、app 金鑰由憑證模組那一條、其餘全在這裡),
    /// 不論撤銷成功、失敗、逾時或位址未確認都照做;撤銷工作只做主機端的事。新增以主機 id 為鍵的本機資料要加在這裡
    /// (`HostRemovalForgetsEverythingTests` 與 `CredentialLifecycleGuardTests` 守門)。
    private func forgetLocalData(of id: UUID, removed: HostConfiguration?) async {
        try? hostService.tokens.setDeviceToken(nil, for: id, connection: removed?.currentConnectionID ?? .legacy(for: id))
        // 本機推播配對紀錄:不依賴撤銷工作是否執行(位址未確認的主機沒有清理工作);主機端移除與後台撤銷仍由撤銷工作做,
        // 它在排程時就記下了配對雜湊。
        pushService?.forgetLocalRecord(hostID: id.uuidString)
        hostConsent.revokeAll(host: id.uuidString)
        fileManagementSettings.forget(hostKey: HostSelection.host(id).storedValue)
        chatModes.forget(hostKey: HostSelection.host(id).storedValue)
        agentRegistrations.forget(hostKey: HostSelection.host(id).storedValue)
        agentList.chatSeen.forget(host: .host(id))
        relayUsageLog.removeHost(id.uuidString)
        if let questionDraftsDirectory { try? FileManager.default.removeItem(at: Self.questionDraftsFolder(questionDraftsDirectory, host: id)) }
        // 刪除主機也清掉它的離線佇列(#301)。
        offlineQueues.discard(.host(id))
        hosts.removeAll { $0.id == id }
        let dropping = connections.drop(id)
        members[.host(id)] = nil
        creationForms[.host(id)] = nil
        conversationPrefetcher?.forget(host: .host(id))
        preferences.removeAll(for: .host(id))
        hostIcons.setIcon(nil, for: id)
        try? FileManager.default.removeItem(at: AgentFileLoads.defaultDownloadDirectory.appending(path: id.uuidString, directoryHint: .isDirectory))
        hostStates[id] = nil
        betaHostServiceOffers[id] = nil
        failovers[id] = nil
        failoverStartOverrides[id] = nil
        connectionProbes[id] = nil
        connectionCredentials.orphans.acknowledge(host: id)
        hostServiceUpdates.store.setDismissedVersion(nil, for: id)
        hostServiceUpdates.upgradePrompts.forget(id)
        if selection == .host(id) { select(validSelection(nil)) } else { rebuildMembers() }
        await conversationCache.removeAll(chatKeyPrefix: HostScopedConversationCache.prefix(scope: HostSelection.host(id).storedValue))
        for task in dropping { await task?.value }
    }

    // MARK: - 同一台主機合併(#780、ADR-0018 主機 ID)

    /// 測試接點(正式程式不讀):最近一次整台刪除的撤銷全部結算(含清理的結果寫進 `deviceKeyLeftBehind`)之後才完成的工作;
    /// 測試 `await` 它來斷言「沒有發生」的事,不必用 `Task.yield` 迴圈猜。
    /// 保留的理由:這些測試用真的(假主機服務)撤銷連線,結算由真 `TaskRetirementExecutor` 驅動,不經 `ManualRetirementExecutor`,
    /// 所以測試端拿不到 `Retirement` 把手;「結算後才寫進 `deviceKeyLeftBehind`」這一步是 model 自己的。
    @ObservationIgnored package private(set) var removalSettlement: Task<Void, Never>?

    /// 配對到不是同一台主機或存檔失敗:剛拿到、不會存下的中繼權杖,經那組自己的中繼連線(新位址、新 app 金鑰)撤銷後丟棄(#1383)。
    /// 撤銷的意圖屬於擁有主機清單的這個 model,不寫在畫面組裝層。
    package func discardUnwantedRelayToken(host: UUID, connection: ConnectionID, address: RelayAddress, token: String, appKey: String) {
        connectionCredentials.retire(
            .discarded(
                token: token, slot: ConnectionSlot(host: host, connection: connection), via: .relay(address),
                attachments: .relay(appKey: appKey), isPendingApproval: false, reason: .wrongHost))
    }

    /// 沒能撤銷的舊裝置權杖留在這台主機的「已配對裝置」裡的主機(#887、#1383):畫面標出來讓使用者自己撤銷。只在這次執行期間記著。
    /// 來源是 `ConnectionCredentials`(撤銷失敗、逾時、沒有撤銷管道、位址未確認一律算)。
    public var possibleOrphanDevices: Set<UUID> { connectionCredentials.orphans.hosts }

    /// 使用者在那台主機的已配對裝置撤銷了任何一筆:提示的使命完成。
    public func acknowledgePossibleOrphan(on id: UUID) { connectionCredentials.orphans.acknowledge(host: id) }

    /// 整台主機被刪掉時沒能請主機撤銷這支裝置的權杖(離線、連不上)的次數:主機上可能還留著這支裝置的配對。
    /// 設定的主機清單顯示一次白話提示,使用者關閉就清掉;只在這次執行期間記著(診斷紀錄另留一行,不含名稱與位址)。
    public var unrevokedRemovedHostCount: Int { connectionCredentials.orphans.removedHostCount }

    public var hasUnrevokedRemovedHost: Bool { unrevokedRemovedHostCount > 0 }

    public func dismissUnrevokedRemovedHostNotice() { connectionCredentials.orphans.dismissRemovedNotice() }

    /// 確認加為連線方式失敗(權杖複製不過去、存檔失敗…)時的白話說明;提問會再出現讓使用者重試,下次確認或「保持分開」時清掉。
    public private(set) var mergeError: DisplayedError?

    /// 使用者看過「公鑰還留在主機上」的提示。
    public func dismissDeviceKeyLeftBehind() { deviceKeyLeftBehind = nil }

    /// 連線回報了主機 ID:存起來，並看有沒有另一台主機是同一台(連線方式不同)——有就等使用者確認，不自動合併。
    public func learnHostServiceID(_ hostServiceID: String, for id: UUID) throws {
        guard var host = hosts.first(where: { $0.id == id }), host.hostServiceID != hostServiceID else { return }
        host.hostServiceID = hostServiceID
        try store.save(host)
        hosts = (try? sortedHosts()) ?? hosts
        guard pendingMerge == nil, let kept = HostMerge.candidate(for: host, among: hosts) else { return }
        // 不比對兩邊的主機身分(#1379、J4):每組連線方式各自驗自己的,使用者確認後直接加成一組。
        pendingMerge = PendingHostMerge(keptID: kept.id, keptName: kept.name, addedID: host.id, addedName: host.name)
    }

    /// 向還不知道主機 ID 的主機讀它(經主機服務;連不上或舊版主機沒有就略過)。
    public func refreshHostServiceIDs() async {
        for host in hosts where host.hostServiceID == nil && canConnect(host) {
            guard let member = members[.host(host.id)],
                let hostServiceID = try? await member.capabilities.connection.hostServiceID()
            else { continue }
            try? learnHostServiceID(hostServiceID, for: host.id)
        }
    }

    /// 使用者確認加為連線方式:新加那筆主機的連線方式附進既有主機(兩組都保留、各自的裝置權杖),祕密、推播配對與圖示歸到既有主機(既有主機自己有的不蓋掉),再刪掉新加那筆。
    /// 不撤銷任何裝置權杖(ADR-0034);權杖先複製到新鍵並讀回確認,任一步失敗就整個中止、兩筆主機與權杖都原樣保留,可重試。
    public func confirmPendingMerge() async throws {
        guard let pending = pendingMerge else { return }
        pendingMerge = nil
        mergeError = nil
        do {
            try await performMerge(pending)
        } catch {
            // 失敗可重試:提問回來、顯示白話原因(兩邊主機與權杖都原樣保留)。
            pendingMerge = pending
            mergeError = DisplayedError(String(localized: "Couldn’t add this connection. Nothing was changed. Try again."), error: error)
            throw error
        }
    }

    private func performMerge(_ pending: PendingHostMerge) async throws {
        guard let kept = hosts.first(where: { $0.id == pending.keptID }), let added = hosts.first(where: { $0.id == pending.addedID }) else { return }
        let result = HostMerge.adding(added, to: kept)
        // 兩台都有推播配對時留下的保留自己的,被併入那組只在後台撤銷(失敗進待撤銷清單重送;#887)。
        let bothPaired =
            pushService.map {
                $0.store.keyHash(forHost: kept.id.uuidString) != nil && $0.store.keyHash(forHost: added.id.uuidString) != nil
            } ?? false
        // 先複製所有權杖並確認(舊鍵這時還在,失敗可重試);舊鍵之後隨 `remove(added.id)` 一併清掉。
        // 存檔前任何一步失敗,都清掉這次已複製出去的新鍵(重試時連線識別會重新產生,不留孤兒)。
        var copiedKeys: [ConnectionID] = []
        do {
            for (from, to) in result.connectionIDMap {
                if try hostService.tokens.copyDeviceToken(from: (added.id, from), to: (kept.id, to)) { copiedKeys.append(to) }
            }
            try moveSettings(from: added.id, to: kept.id)
            try store.save(result.host)
        } catch {
            for key in copiedKeys { try? hostService.tokens.setDeviceToken(nil, for: kept.id, connection: key) }
            throw error
        }
        if bothPaired, let push = pushService { push.forget(hostID: added.id.uuidString, installer: nil) }
        hosts = (try? sortedHosts()) ?? hosts
        dropChannel(of: kept.id)
        members[.host(kept.id)] = nil
        if selection == .host(added.id) { select(.host(kept.id)) }
        try await remove(added.id, cleansUpHost: false)
        changeRecorder?.hostSaved(kept.id)
        changeRecorder?.hostDeleted(added.id)
    }

    /// 使用者選擇不合併(例如複製的虛擬機):兩台都留著，新加的標記為不再詢問。
    public func declinePendingMerge() throws {
        guard let pending = pendingMerge else { return }
        pendingMerge = nil
        mergeError = nil
        guard let added = hosts.first(where: { $0.id == pending.addedID }) else { return }
        try store.save(HostMerge.declined(added))
        hosts = (try? sortedHosts()) ?? hosts
    }

    /// 把被併入主機的祕密、推播配對、圖示與寫入同意搬到留下的主機;留下的主機已有的不蓋掉。
    private func moveSettings(from retiredID: UUID, to keptID: UUID) throws {
        if try credentials.secrets.secret(for: keptID) == nil, let secret = try credentials.secrets.secret(for: retiredID) {
            try credentials.secrets.setSecret(secret, for: keptID)
        }
        if let store = pushService?.store, let keyHash = store.keyHash(forHost: retiredID.uuidString),
            store.keyHash(forHost: keptID.uuidString) == nil
        {
            // 清掉舊對應會一併清掉註冊紀錄與種類:先讀出來再寫回。
            let registeredToken = store.registeredTokens[keyHash]
            let kinds = store.kinds(forKeyHash: keyHash)
            store.setKeyHash(nil, forHost: retiredID.uuidString)
            store.setKeyHash(keyHash, forHost: keptID.uuidString)
            store.setRegisteredToken(registeredToken, forKeyHash: keyHash)
            store.setKinds(kinds, forKeyHash: keyHash)
        }
        if hostIcons.icon(for: keptID) == nil, let icon = hostIcons.icon(for: retiredID) { hostIcons.setIcon(icon, for: keptID) }
        // 檔案管理的開關與同意(#1136):兩台是同一台主機,使用者對這台主機的同意仍有效,所以沿用 Agent 整合的規則——
        // 留下的主機自己有任何紀錄就以它為準(不蓋掉),完全沒有才沿用被併入的;被併入的那份之後由 `remove` 清掉。
        let keptKey = HostSelection.host(keptID).storedValue
        let retiredKey = HostSelection.host(retiredID).storedValue
        fileManagementSettings.merge(from: retiredKey, into: keptKey)
        let keyFeature = HostWriteFeatureID.authorizedKey
        if hostConsent.isGranted(keyFeature, host: retiredID.uuidString) { hostConsent.grant(keyFeature, host: keptID.uuidString) }
    }

    /// 主機服務的安裝器(只有 SSH 主機;HTTPS 與 Demo 主機沒有)。引導與主機首頁的「安裝或更新主機服務」共用。
    /// 新增主機引導的 Agent 整合頁(#828):存好的主機的整合 model 與它已啟用的 Agent。沒有主機服務連線時沒有這一頁。
    func agentIntegrationOffer(for configuration: HostConfiguration) -> (model: AgentIntegrationModel, enabled: () -> Set<AgentID>)? {
        let host = HostSelection.host(configuration.id)
        guard let model = member(for: host).agentIntegrationModel() else { return nil }
        return (model, { [weak self] in self?.enabledAgents(on: host) ?? [] })
    }

    /// 在既有主機新增、換服務或重新配對一組中繼連線(#1331、#1375):配對得到的中繼連線併進**原本那台主機**當一組連線方式,不另存新主機;
    /// `selecting` 為真時切過去。不經 HTTPS／SSH 連線、不呼叫 `relay.access`、不複製其他連線的裝置權杖。
    /// 裝置權杖是這次配對新發的(新裝置),存在中繼那一組的鍵下;原本的連線與權杖不動。已有中繼那組就換掉它的位址(識別不變)。
    /// `expectedIdentity`:這次配對預期的主機身分(配對 model 交來:釘住的身分,或使用者確認接受的那一把新公鑰);`nil` 是沒有額外預期,
    /// 既有那組仍須是它自己釘住的身分。**任何其他公鑰都擋(`differentHost`)**;換身分只影響這一組。
    /// 金鑰、權杖、主機任何一步失敗都還原,不留半套;成功後走一般的存檔流程(關舊連線、主動探測)。
    func applyRelayPairing(
        to previous: HostConfiguration, address: RelayAddress, deviceToken: String, appKey: String, selecting: Bool = true,
        expectedIdentity: ExpectedHostIdentity?
    ) throws {
        // 引導進行中使用者可能改過這台主機:以目前存著的為準,不在才用開引導時那份。
        let current = hosts.first { $0.id == previous.id } ?? previous
        let connectionID: ConnectionID
        let updated: HostConfiguration
        if let existing = current.connections.first(where: { $0.connection.method == .relay }) {
            connectionID = existing.id
            // 重新配對(#1375)不改目前使用的連線。
            let replaced = current.replacingConnection(existing.id, with: .relay(address))
            updated = selecting ? replaced.selectingConnection(existing.id) : replaced
        } else {
            connectionID = ConnectionID(UUID())
            let added = current.addingConnection(.relay(address), id: connectionID)
            updated = selecting ? added.selectingConnection(connectionID) : added
        }
        // 這組原本釘住的主機公鑰:掃到的不是同一台主機就拒絕(#1375;只比這組自己的,不比其他連線方式)。
        let oldRelay = current.connections.first { $0.id == connectionID }?.connection.relay
        // 公鑰必須是預期的那一把;身分寫入只經 `replacingConnection`(`HostConnectionEntry.replace`)。
        if let oldRelay, !(expectedIdentity ?? .pinned(oldRelay.hostIdentity)).admits(publicKeyHex: address.hostPublicKey) {
            throw RelayHostSupportError.differentHost
        }
        // 先存新的、再撤銷舊的(#1383):新權杖與 app 金鑰寫入並讀回 → 存主機設定並同步更新記憶體的 hosts(其他存檔不會把舊位址寫回)→
        // 才經**新的**中繼連線(新位址、新 app 金鑰)以舊權杖撤銷。撤銷期間這組的撥號在閘門等待(同一把 app 金鑰同時連中繼會以 4000 互踢),
        // 租約釋放後以新憑證撥號。順序、共用權杖、期限、孤兒提示都在 `ConnectionCredentials`。
        let slot = ConnectionSlot(host: updated.id, connection: connectionID)
        // 只有被換掉的中繼那組正是在用的(目前使用,或備援下實際在用)才需要重建連線;否則別的連線照常跑,不關、不重建。
        let replacedIsInUse = current.currentConnectionID == connectionID || failovers[updated.id]?.engine.active == connectionID
        try connectionCredentials.install(
            IssuedCredential(deviceToken: deviceToken, attachments: .relay(appKey: appKey)), at: ConnectionRef(slot: slot, method: .relay), in: updated,
            isUnconfirmed: current.needsReconfirmation(of: connectionID)
        ) {
            try store.save(updated)
            replaceHost(updated)
        }
        if oldRelay == nil || replacedIsInUse { didSave(updated, selectingHost: false, replacing: current) }
    }

    /// 這台主機目前有沒有成員(連線與 model);測試用。
    package func hasLiveConnection(for id: UUID) -> Bool { members[.host(id)] != nil }

    func hostServiceInstaller(for configuration: HostConfiguration) -> HostServiceInstaller? {
        connections.ssh.hostServiceInstaller(for: configuration)
    }

    /// 點了推播通知(純函式,不改畫面狀態)：轉成配對主機上該 Agent 的聊天目的地;主機服務通知回傳要開主機服務子頁的主機。所有主機都在同一個列表，所以不改選取中主機。
    /// 不認得的配對(主機已移除)不動。
    @discardableResult
    public func open(_ route: PushRoute, pairings: any PushPairingStore) -> PushDestination? {
        if route.event == PushRoute.testEvent { return nil }
        // 每日上限是會員層級(不分主機),配對已不認得也要能開帳號頁。
        if route.event == PushRoute.dailyLimitEvent { return .accountNotifications }
        // 方案用量(#794):開所有主機用量頁(同一帳號在多台主機合併成一列)。
        // 配對不認得(主機已移除)時退到選取中的已存主機;都沒有就只開 app。
        if route.event == PushRoute.usageAlertEvent {
            return (pairedHostID(of: route, pairings: pairings) ?? selectedSavedHostID) == nil ? nil : .allUsage
        }
        // 新裝置核准(#1016):開被點通知那台主機的核准畫面;配對不認得時同上退到選取中的已存主機。
        if route.event == PushRoute.deviceApprovalEvent {
            guard let id = pairedHostID(of: route, pairings: pairings) ?? selectedSavedHostID else { return nil }
            return deviceApprovalDestination(host: id)
        }
        // 即時動態與小工具(#763):沒有推播配對的主機,配對欄位是 `local:<主機 id>`。
        let resolvedHostID = route.keyHash.hasPrefix(LiveActivityRules.localPairingPrefix)
            ? String(route.keyHash.dropFirst(LiveActivityRules.localPairingPrefix.count)) : pairings.host(forKeyHash: route.keyHash)
        guard let hostID = resolvedHostID, let id = UUID(uuidString: hostID),
              hosts.contains(where: { $0.id == id }) else { return nil }
        if let event = route.event {
            switch event {
            case PushRoute.hostOfflineEvent, PushRoute.hostRecoveredEvent: return .hostPage(id)
            case _ where event.hasPrefix(PushRoute.hostServiceEventPrefix): return .hostService(id)
            // 不認得的 event(後台新增、這版 app 還不懂):只開 app。
            default: return nil
            }
        }
        guard let paneID = route.paneID else { return nil }
        return .chat(ChatRoute(host: .host(id), paneID: paneID))
    }

    /// 點通知開出的聊天是不是已經不在主機上(讀一次新的清單);讀不到主機時不下結論。
    package func conversationIsGone(_ route: ChatRoute) async -> Bool {
        await member(for: route.host).list.updates.readNow()?.conversationIsGone(paneID: route.paneID) == true
    }

    /// 通知配對對得上、而且還在列表上的主機。
    private func pairedHostID(of route: PushRoute, pairings: any PushPairingStore) -> UUID? {
        pairings.host(forKeyHash: route.keyHash).flatMap(UUID.init(uuidString:)).flatMap { id in
            hosts.contains(where: { $0.id == id }) ? id : nil
        }
    }

    /// 選取中的主機(是已存主機才算);配對不認得時的退路。
    private var selectedSavedHostID: UUID? {
        if case .host(let id) = selection, hosts.contains(where: { $0.id == id }) { return id }
        return nil
    }

    private func deviceApprovalDestination(host id: UUID) -> PushDestination? {
        let model = deviceApprovalModelOverride.map { $0(id) } ?? members[.host(id)]?.deviceApprovals
        return Self.deviceApprovalDestination(host: id, model: model)
    }

    /// 換掉一台主機的核准 model 的來源(只有建構時給,測試用:成員要真連線才有核准 model);`nil` 用成員自己的。
    @ObservationIgnored let deviceApprovalModelOverride: (@MainActor (UUID) -> DeviceApprovalsModel?)?

    @ObservationIgnored let relayPairingOverride: RelayPairingModel.Pair?

    /// 點新裝置核准通知(#1016)要開什麼:只有「確定這支裝置能核准」才開核准畫面。
    /// 還沒讀完能力與唯讀(冷啟動、`run()` 還在連線)、唯讀、主機服務不支援都只開 app——核准提示等連上後自己會出現,不必搶在讀完前切畫面。
    static func deviceApprovalDestination(host id: UUID, model: DeviceApprovalsModel?) -> PushDestination? {
        guard let model, model.canOpenFromNotification else { return nil }
        return .deviceApproval(id)
    }

    /// 啟動時：這支裝置被別支關閉了就把「通知」區塊改回關閉，之後才補註冊(APNs token 換了、舊版 app 的配對)。
    public func refreshPushRegistrations() async {
        // Demo 模式不註冊推播(#741);結束後補做。
        guard !isDemoMode else { return }
        await pushService?.refreshAtLaunch()
    }

    /// 點了推播通知(用 app 的推播紀錄)。
    @discardableResult
    public func open(_ route: PushRoute) -> PushDestination? {
        guard let pushService else { return nil }
        return open(route, pairings: pushService.store)
    }

    /// 這支手機上的中繼服務(部署、清單;與會員登入無關,purrdr.host#329);組合根接上,沒接就沒有中繼引導。
    public var relayServices: RelayBindingModel?

    @ObservationIgnored public private(set) lazy var connectionAdditions = ConnectionAdditions { [weak self] method, mode, host in
        guard let self else { return nil }
        switch method {
        case .relay: return screens.relayConnectionAddition(for: host, mode: mode)
        case .tailscaleSSH, .openSSH, .https:
            guard mode == .adding else { return nil }
            return screens.formConnectionAddition(method, for: host)
        }
    }

    /// 引導最後一頁判斷有沒有登入用的檢查(同推播開關)。沒有推播服務就當沒登入。
    var guideSignedInCheck: @MainActor () async -> Bool {
        { [pushService] in
            guard let pushService else { return false }
            return await pushService.isSignedIn()
        }
    }

    /// 連線測試、配對與撤銷等「還沒有連線」的流量依主機 id 記進數據用量(#353);沒有計量時不記。
    var trafficProvider: (UUID) -> TrafficRecording {
        { [trafficMeter] id in trafficMeter?.recorder(for: id.uuidString) ?? { _, _ in } }
    }

    // MARK: - Demo 模式(#741)

    /// Demo 模式:全域的開／關。開啟時只有範例主機(Demo 主機與示範主機),真實主機與它們的聊天全部隱藏、
    /// 不連線、不註冊推播、不同步;不持久化,app 重新啟動一律回到非 Demo。入口只有首次導覽頁與帳號與設定的開關。
    public private(set) var isDemoMode = false {
        didSet { agentList.isAwaitingFirstHost = hosts.isEmpty && !isDemoMode }
    }

    /// 進入 Demo 模式前的選取中主機與目前主機;結束時還原。
    private var preDemoState: (selection: HostSelection, currentHost: HostSelection?)?

    /// 現在結束 Demo 模式會回到哪裡:有已存主機回聊天列表,沒有回首次導覽頁。
    public var demoExitDestination: DemoExitDestination { hosts.isEmpty ? .welcome : .chats }

    /// 開啟 Demo 模式:真實主機收起來(關掉它們的連線),列表只剩範例主機。
    public func enterDemoMode() {
        guard !isDemoMode else { return }
        preDemoState = (selection, agentList.currentHost)
        isDemoMode = true
        // 不存進本機:Demo 中的選取與目前主機結束後要還原成原本的。
        agentList.currentHost = nil
        selection = .demo
        rebuildMembers()
        connections.disconnectRealHosts()
    }

    /// 不是畫面要觀察的狀態:放進 `@Observable` 追蹤會讓註冊動作觸發 SwiftUI 重算。
    @ObservationIgnored
    private var demoExitObservers: [ObjectIdentifier: DemoExitObserver] = [:]

    private struct DemoExitObserver {
        weak var owner: AnyObject?
        let action: @MainActor () -> Void
    }

    /// 註冊 Demo 結束時的回呼(每個視窗的導覽狀態一個;結束 Demo 的任何路徑都會呼叫,含 Demo 中儲存自己的主機)。
    /// 以 `owner` 身分去重(同一個 owner 再註冊是取代),owner 釋放後自動清掉,所以重複呼叫不會累積。
    public func addDemoExitObserver(owner: AnyObject, _ action: @escaping @MainActor () -> Void) {
        demoExitObservers = demoExitObservers.filter { $0.value.owner != nil }
        demoExitObservers[ObjectIdentifier(owner)] = DemoExitObserver(owner: owner, action: action)
    }

    /// 目前還活著的 Demo 結束回呼數(測試用)。
    package var demoExitObserverCount: Int { demoExitObservers.values.filter { $0.owner != nil }.count }

    /// 結束 Demo 模式:範例資料清掉(聊天、送出的訊息、離線佇列),真實主機回來並還原進入前的選取。
    @discardableResult
    public func exitDemoMode() -> DemoExitDestination {
        guard isDemoMode else { return demoExitDestination }
        isDemoMode = false
        let restored = preDemoState
        preDemoState = nil
        discardDemoData()
        selection = validSelection(restored?.selection ?? selectionStore.load())
        rebuildMembers()
        if let current = restored?.currentHost, agentList.hostLabel(of: current) != nil { agentList.currentHost = current }
        // 結束後補上 Demo 期間沒做的推播註冊。
        Task { await refreshPushRegistrations() }
        for observer in demoExitObservers.values where observer.owner != nil { observer.action() }
        return demoExitDestination
    }

    /// 範例主機的聊天、離線佇列與 Demo 主機自己的記憶體狀態不留到下一次 Demo。
    private func discardDemoData() {
        let demoHosts: [HostSelection] = [.demo] + demoCompanions.map { .host($0.id) }
        for host in demoHosts {
            members[host] = nil
            creationForms[host] = nil
            offlineQueues.discard(host)
        }
        guard let reset = demoReset else { return }
        Task { await reset() }
    }

    // MARK: - 連線韌性(行為規格 §7.4、§7.5;實作在 `HostConnectionManager`)

    /// 網路路徑改變:丟棄所有主機的連線並讓列表重連;第一次回報只記錄。
    /// - Returns: 丟棄連線並重連的 task(沒有要重設時是 `nil`);呼叫端不必等它，測試用來對齊。
    @discardableResult
    public func networkPathChanged(_ signature: String) -> Task<Void, Never>? {
        connections.networkPathChanged(signature)
    }

    public func sceneDidEnterBackground(at date: Date) {
        connections.sceneDidEnterBackground(at: date)
    }

    /// 回到前景(#550):背景超過保留時間就丟棄重撥,沒超過沿用現有連線。
    public func sceneDidBecomeActive(at date: Date) async {
        await connections.sceneDidBecomeActive(at: date)
        await recordRelayUsage()
    }

    public func usesRelayMode(_ id: UUID) -> Bool {
        hosts.first { $0.id == id }.flatMap(relayAddress(of:)) != nil
    }

    private func relayAddress(of host: HostConfiguration) -> RelayAddress? {
        host.connections.lazy.compactMap { $0.connection.relay }.first
    }

    /// 中繼服務頁與主機用量頁共用的 model;第一次用到才建立,那時 `relayUsageLog` 已由 composition root 換好。
    @ObservationIgnored private(set) lazy var relayUsage = RelayUsageModel(
        sources: { [weak self] in self?.relayUsageSources() ?? [] }, log: relayUsageLog)

    /// 有中繼連線方式的已存主機,各自經現有連線讀 `relay.status` 的來源;Demo 模式沒有。
    func relayUsageSources(only hostID: UUID? = nil) -> [RelayUsageModel.Source] {
        guard !isDemoMode else { return [] }
        return hosts.compactMap { host in
            guard hostID == nil || host.id == hostID, let relayAddress = relayAddress(of: host),
                let reader = hostStatusConnection(for: host.id) as? any HostRelayStatusReading
            else { return nil }
            return RelayUsageModel.Source(hostID: host.id, hostName: host.name, relayURL: relayAddress.relayURL, reader: reader)
        }
    }

    /// 讀一次各中繼主機的用量並記進每日統計(回前景時);連不上的略過、不補零。
    @discardableResult
    func recordRelayUsage(only hostID: UUID? = nil) async -> Bool {
        let sources = relayUsageSources(only: hostID)
        guard !sources.isEmpty else { return false }
        let model = RelayUsageModel(sources: { sources }, log: relayUsageLog)
        await model.load()
        return sources.contains { model.statusReportedNoUsage(for: $0.hostID) }
    }

    // MARK: - 內部

    /// 重算哪些 HTTPS 主機在這支裝置沒有裝置權杖(讀 Keychain,所以不在每次畫列表時做)。
    private func refreshPairing() {
        let tokens = hostService.tokens
        for host in hosts {
            let unpaired = adapter(for: host).traits.usesHostService && (try? tokens.deviceToken(for: host)) == nil
            ensureState(for: host.id).setPaired(!unpaired)
        }
    }

    /// 這台主機的狀態;還沒建立(不是已存主機、或還沒讀進清單)時是預設值:已配對、沒有版本、沒有唯讀。
    private func state(for id: UUID) -> HostState {
        hostStates[id] ?? HostState()
    }

    /// 這台已存主機的唯讀狀態(聊天與主機頁共用)。
    package func readOnlyTracker(for id: UUID) -> ReadOnlyDeviceTracker { ensureState(for: id).readOnly }

    /// 取得(沒有就建立)這台已存主機的狀態。只在改狀態與建成員時呼叫,不在畫面計算裡。
    private func ensureState(for id: UUID) -> HostState {
        if let existing = hostStates[id] { return existing }
        let created = HostState()
        hostStates[id] = created
        return created
    }

    /// 「已配對、不需重新確認」:能用這台主機的連線讀取狀態與用量的唯一判斷(#669)。
    private func canConnect(_ host: HostConfiguration) -> Bool {
        state(for: host.id).isPaired && !host.needsReconfirmation
    }

    private func sortedHosts() throws -> [HostConfiguration] {
        try roster.sortedHosts()
    }

    private func validSelection(_ stored: HostSelection?) -> HostSelection {
        switch stored {
        case _ where isDemoMode: return .demo
        case .host(let id)? where hosts.contains(where: { $0.id == id }): return .host(id)
        default:
            // 還沒配對的 HTTPS 主機連不上，有其他主機時不預設選它。
            let preferred = hosts.first { state(for: $0.id).isPaired } ?? hosts.first
            return preferred.map { .host($0.id) } ?? .demo
        }
    }

    private func pushSupport(of host: HostSelection) -> HostPushSupport {
        guard case .host(let id) = host, let configuration = hosts.first(where: { $0.id == id }) else { return .demoHost }
        // 沒有裝置權杖連不上主機服務：先說明要配對(#295),配對後才看得到能不能裝。
        guard state(for: id).isPaired else { return .needsPairing }
        guard !configuration.needsReconfirmation else { return .unsupported }
        guard members[host]?.push.isAvailable == true else { return .unsupported }
        // 版本還不知道(還沒連上)時先當可開：開啟時主機服務太舊會說明要更新。
        let hostState = state(for: id)
        guard adapter(for: configuration).traits.pushViaHostService, let installed = hostState.hostServiceVersion,
            !hostState.supports(.pushPlugin)
        else { return .supported }
        return .needsHostService(
            version: HostServiceRequirement.minimumVersion.description, update: HostServiceUpdates.commands(installed: installed))
    }

    func hostServiceVersion(of host: HostSelection) -> HostServiceVersion? {
        guard case .host(let id) = host else { return nil }
        return state(for: id).parsedHostServiceVersion
    }

    /// 這台主機的推播經主機服務(HTTPS 與 SSH 橋接都是,#932)。
    private func pushViaHostService(_ host: HostSelection) -> Bool {
        guard case .host(let id) = host else { return false }
        return hosts.first { $0.id == id }.map { adapter(for: $0).traits.pushViaHostService } ?? false
    }

    private func usesHostService(_ configuration: HostConfiguration) -> Bool {
        adapter(for: configuration).traits.usesHostService
    }

    private func icon(of host: HostSelection) -> HostIcon {
        roster.icon(of: host)
    }

    private func companion(_ id: UUID) -> DemoCompanionHost? {
        roster.companion(id)
    }

    /// 列表上的主機：所有已存主機(依名稱);Demo 主機與它的示範主機(#34)只在沒有已存主機或選了 Demo 時。
    private var listedHosts: [HostSelection] {
        if isDemoMode { return [.demo] + demoCompanions.map { .host($0.id) } }
        return hosts.map { .host($0.id) }
    }

    private func needsReconfirmation(_ host: HostSelection) -> Bool {
        guard case .host(let id) = host else { return false }
        return hosts.first { $0.id == id }?.needsReconfirmation ?? false
    }

    /// 依列表上的主機重建成員;已有的成員沿用(連線、列、草稿不重建)。
    private func rebuildMembers() {
        let wanted = listedHosts
        for host in hosts { _ = ensureState(for: host.id) }
        members = members.filter { wanted.contains($0.key) }
        for host in wanted where members[host] == nil {
            members[host] = makeMember(host)
        }
        let sources = wanted.compactMap { host in
            members[host].map { member in
                MergedAgentListModel.Source(
                    host: host, name: name(of: host), icon: icon(of: host), list: member.list, actions: member.actions,
                    notes: member.capabilities.youShouldKnow.value == nil ? nil : member.youShouldKnow, needsReconfirmation: needsReconfirmation(host))
            }
        }
        agentList.isAwaitingFirstHost = hosts.isEmpty && !isDemoMode
        agentList.update(sources: sources, selected: selection)
    }

    /// 某台主機的離線佇列(#301):第一次用到時從本機讀回。補送前以新鮮的快照確認 Agent 目前的狀態。
    public func offlineQueue(for host: HostSelection) -> OfflineQueue {
        offlineQueues.queue(for: host)
    }

    /// 某台主機的成員;不在列表上時(例如剛刪除的主機還開著的畫面)暫時建一個不保留的。
    package func creationForms(for host: HostSelection) -> CreationForms {
        if let forms = creationForms[host] { return forms }
        let forms = CreationForms()
        creationForms[host] = forms
        return forms
    }

    package func member(for host: HostSelection) -> HostMember {
        members[host] ?? makeMember(host)
    }

    private func makeMember(_ host: HostSelection) -> HostMember {
        let member = makeMemberConnections(host)
        member.creationForms = creationForms(for: host)
        member.currentMember = { [weak self] in self?.member(for: host) }
        // 主機更新來源讀到的 Agent 列表交給離線佇列(#301):重連後的第一份就補送。
        let queue = offlineQueue(for: host)
        member.list.updates.onSnapshot = { [weak queue, weak member, weak self] snapshot in
            queue?.receive(snapshot)
            member?.actions.confirmCloses(with: snapshot)
            // 通知要寫得出來源名稱(#1604):主機回報的來源交給 App Group 對應表。
            if case .host(let id) = host {
                let names = Dictionary(snapshot.agentSources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
                self?.pushService?.updateSourceNames(names, forHost: id.uuidString)
            }
        }
        member.list.updates.onConnected = { [weak member, weak self] in
            member?.connectionEstablished()
            if case .host(let id) = host, let self {
                member?.registerActivations(
                    hostKey: host.storedValue, enabled: { [weak self] in self?.enabledAgents(on: .host(id)) ?? [] }, store: self.agentRegistrations,
                    onFailure: { [weak self] in self?.diagnostics.error("Couldn’t register the activated agents on a host") })
            }
            if case .host(let id) = host { Task { await self?.recordRelayUsage(only: id) } }
        }
        attachRelayDiagnostics(to: member, host: host)
        return member
    }

    private func makeMemberConnections(_ host: HostSelection) -> HostMember {
        if case .host(let id) = host, let companion = companion(id) {
            return HostMember(
                host: host, hostID: Self.demoID, capabilities: connections.demo.companionCapabilities(channel: companion.channel, hostService: companion.hostService),
                preferences: preferences.store(for: host), push: pushService, environment: memberEnvironment)
        }
        let storedConfiguration: HostConfiguration? = switch host {
        case .demo: nil
        case .host(let id): hosts.first { $0.id == id }
        }
        guard let stored = storedConfiguration else {
            return HostMember(
                host: host, hostID: Self.demoID, capabilities: connections.demo.demoHostCapabilities(),
                preferences: preferences.store(for: host), push: pushService, environment: memberEnvironment)
        }
        let configuration = effectiveConfiguration(stored)
        // 同步改了位址或 host key、使用者還沒重新確認:不開任何連線(#572)。
        let capabilities = configuration.needsReconfirmation
            ? SSHHostAdapter.blocked(configuration, consent: hostConsent)
            : adapter(for: configuration).capabilities(for: configuration)
        return HostMember(
            host: host, hostID: configuration.id.uuidString, capabilities: capabilities,
            preferences: preferences.store(for: host), push: pushService, environment: memberEnvironment, state: state(for: configuration.id),
            traits: adapter(for: configuration).traits, approvalClaims: connectionAdditions.approvalClaims(forHost: configuration.id),
            connectionForErrorText: configuration.connection)
    }

    /// 連線方式 → adapter:全 app 唯一依連線方式分派的地方。
    private func adapter(for configuration: HostConfiguration) -> any HostAdapter {
        connections.adapter(for: configuration)
    }

    /// 存下偵測到的作業系統。不是使用者的修改，不通知主機同步(作業系統也不同步);連線不重建。
    /// 存不進去時只留診斷紀錄：這次執行仍用偵測結果，下次啟動再偵測一次，不必打斷使用者。
    private func recordOperatingSystem(_ operatingSystem: HostOperatingSystem, for id: UUID) {
        guard let index = hosts.firstIndex(where: { $0.id == id }), hosts[index].operatingSystem == nil else { return }
        hosts[index].operatingSystem = operatingSystem
        do {
            try store.save(hosts[index])
        } catch {
            diagnostics.error("Couldn’t save the detected operating system (\(operatingSystem.rawValue)) for host \(id): \(error)")
        }
    }

    /// 存下第一次連上時看到的主機身分(purrdr.ios#903)。已記下就不覆蓋(換身分要使用者移除再重新配對);
    /// 不是使用者的修改,不通知主機同步。存不進去只留診斷紀錄,下次連上再記一次。
    package func recordHostIdentity(_ fingerprint: HostKeyFingerprint, at slot: ConnectionSlot) {
        let (id, entryID) = (slot.host, slot.connection)
        // 身分記在連線的那一組(#1379、J1)。還沒記下才記;需要重新確認時(換了位址)舊 pin 已作廢,重新確認看到的身分要能覆寫它。
        guard let index = hosts.firstIndex(where: { $0.id == id }),
              hosts[index].identityPin(of: entryID) == nil || hosts[index].needsReconfirmation(of: entryID) else { return }
        hosts[index] = hosts[index].settingIdentityPin(fingerprint, for: entryID)
        do {
            try store.save(hosts[index])
        } catch {
            diagnostics.error("Couldn’t save the host identity for host \(id): \(error)")
        }
    }

    private func dropChannel(of id: UUID) {
        connections.drop(id)
    }

    // MARK: - 連線方式頁(#1269、ADR-0033、ADR-0034)

    /// 一台主機的連線方式列(順序即優先序)。
    public func connectionRows(of id: UUID) -> [HostConnectionRow] {
        guard let host = hosts.first(where: { $0.id == id }) else { return [] }
        return host.connections.map { entry in
            let single = host.selectingConnection(entry.id)
            return HostConnectionRow(
                id: entry.id, method: entry.connection.method, detail: adapter(for: single).addressDescription(of: single),
                isCurrent: entry.id == host.currentConnectionID)
        }
    }

    /// 拖拉排序:給新的識別順序(必須是現有識別的排列)。只改本機順序,不重連、不同步。
    public func reorderConnections(of id: UUID, to ids: [ConnectionID]) throws {
        guard let host = hosts.first(where: { $0.id == id }), let updated = host.reorderingConnections(ids), updated != host else { return }
        try commitLocalConnectionChange(updated)
    }

    /// 指定「目前使用」:連線換成那一組(舊連線關閉重建,並做一次主動探測);同步與分享帶的連線也跟著換。
    public func selectConnection(_ connection: ConnectionID, of id: UUID) throws {
        guard let host = hosts.first(where: { $0.id == id }), host.currentConnectionID != connection,
            host.connections.contains(where: { $0.id == connection })
        else { return }
        let updated = host.selectingConnection(connection)
        try store.save(updated)
        // 使用者明確指定:備援開著時也從這組開始,不被改回優先序第一組。
        if updated.automaticFailover { failoverStartOverrides[id] = connection }
        didSave(updated, selectingHost: false)
    }

    /// 連線編輯頁的「改用這組連線」(#1498)只在這一組不是目前使用時提供。
    public func canUseConnection(_ connection: ConnectionID, of id: UUID) -> Bool {
        guard let host = hosts.first(where: { $0.id == id }) else { return false }
        return host.currentConnectionID != connection && host.connections.contains { $0.id == connection }
    }

    /// 「改用這組連線」:改用成功回 `true`(畫面接著退回連線方式頁);不是可改用的那組(已是目前使用、不存在)回 `false`。
    @discardableResult
    public func useConnection(_ connection: ConnectionID, of id: UUID) throws -> Bool {
        guard canUseConnection(connection, of: id) else { return false }
        try selectConnection(connection, of: id)
        return true
    }

    /// 自動備援開關:只有存 2 組以上才能開(否則維持關)。只存這支裝置、不同步;備援引擎在 P15。
    public func setAutomaticFailover(_ enabled: Bool, of id: UUID) throws {
        guard var host = hosts.first(where: { $0.id == id }) else { return }
        host.automaticFailover = enabled && host.connections.count >= 2
        // 關閉自動備援時一併收回中繼同意,之後重開不會直接恢復舊同意。
        if !host.automaticFailover { host.allowsRelayFailover = false }
        guard host != hosts.first(where: { $0.id == id }) else { return }
        try commitLocalConnectionChange(host)
    }

    /// 同意(或收回)自動備援可以換到中繼:會用到每日訊息額度與裝置名額,要使用者明確同意。只有存了中繼那一組才能同意。
    public func setRelayFailoverConsent(_ allowed: Bool, of id: UUID) throws {
        guard var host = hosts.first(where: { $0.id == id }) else { return }
        host.allowsRelayFailover = allowed && host.connections.contains { $0.connection.method == .relay }
        guard host != hosts.first(where: { $0.id == id }) else { return }
        try commitLocalConnectionChange(host)
    }

    /// 這一組能不能刪:主機還有其他組時才行(最後一組不能刪)。
    public func canRemoveConnection(_ connection: ConnectionID, of id: UUID) -> Bool {
        guard let host = hosts.first(where: { $0.id == id }) else { return false }
        return host.connections.count > 1 && host.connections.contains { $0.id == connection }
    }

    enum ConnectionRemoval: Equatable {
        case connectionOnly
        case wholeHost(HostDeletionRequest)
    }

    func connectionRemoval(of connection: ConnectionID, on id: UUID) -> ConnectionRemoval? {
        guard let host = hosts.first(where: { $0.id == id }), host.connections.contains(where: { $0.id == connection }) else { return nil }
        return canRemoveConnection(connection, of: id) ? .connectionOnly : .wholeHost(HostDeletionRequest(id: id, name: host.name))
    }

    /// 刪一組連線方式:最後一組不能刪。刪掉的那組的裝置權杖清掉並請主機撤銷(HTTPS 直接撤銷;SSH 組經臨時橋接、中繼組連同後台配對,
    /// 不等待、失敗不擋刪除);刪的是目前使用那組時改用第一組並重連。回傳是否真的刪了。
    @discardableResult
    public func removeConnection(_ connection: ConnectionID, of id: UUID) throws -> Bool {
        guard let host = hosts.first(where: { $0.id == id }), var updated = host.removingConnection(connection) else { return false }
        if updated.connections.count < 2 { updated.automaticFailover = false }
        if !updated.automaticFailover { updated.allowsRelayFailover = false }
        if !updated.connections.contains(where: { $0.connection.method == .relay }) { updated.allowsRelayFailover = false }
        let removed = host.selectingConnection(connection)
        let secret = try? credentials.secrets.secret(for: id)
        try store.save(updated)
        connectionAdditions.connectionRemoved(connection, onHost: id)
        // 最後一組 OpenSSH 被刪:共用的密碼或私鑰不再有人用,一併清掉(先前連線備份還記著 OpenSSH 時留著,改回去才不必重新輸入)。
        if !updated.connections.contains(where: { $0.connection.method == .openSSH }), updated.previousConnection(.openSSH) == nil {
            try? credentials.secrets.setSecret(nil, for: id)
        }
        // 這一組的權杖退役(#1383):清本機鍵、經它自己的連線方式請主機撤銷(不等待、失敗標孤兒、不擋刪除)。
        // 還沒重新確認的主機(同步來的位址可能被改過)不送出祕密或權杖,只刪本機權杖並標出(#572)。
        connectionCredentials.retire(
            .connectionRemoved(slot: ConnectionSlot(host: id, connection: connection), connection: removed.connection, secret: secret, in: host))
        // 被刪的是中繼那組:這支裝置在這台主機的 app 金鑰不再有人用(撤銷已帶著它的副本)。
        if removed.relay != nil, !updated.connections.contains(where: { $0.connection.method == .relay }) {
            try? hostService.relayAppKeys.setAppKey(nil, for: id)
        }
        // 備援引擎正在用的那條被刪(不是存下的「目前使用」):它的權杖已清,不能繼續連著,同樣要重建連線。
        if host.currentConnectionID == connection || failovers[id]?.engine.active == connection {
            didSave(updated, selectingHost: false)
        } else {
            replaceHost(updated)
        }
        return true
    }

    // MARK: - 自動備援(#1271、ADR-0033)

    /// 這台主機的自動備援狀態(畫面用);沒開自動備援時是 `nil`。
    public func failoverStatus(of id: UUID) -> HostFailoverStatus? {
        _ = failoverRevision
        guard let stored = hosts.first(where: { $0.id == id }), let failover = failover(for: stored) else { return nil }
        return failover.status
    }

    /// 狀態卡的「切回」:清掉備援、從優先序第一組重新建立連線。
    public func switchBackToPreferred(of id: UUID) {
        guard let stored = hosts.first(where: { $0.id == id }), let failover = failover(for: stored) else { return }
        let decision = failover.engine.switchBack(now: Date())
        failover.switchedAutomatically = false
        failover.noneAvailable = false
        applyFailover(decision, hostID: id, failover: failover, reason: "switch_back")
        failoverRevision += 1
    }

    /// 開了自動備援(而且有 2 組以上)的主機才有引擎;設定變了(識別、種類、目前使用、中繼同意)就重建。
    private func failover(for stored: HostConfiguration) -> HostFailover? {
        guard stored.automaticFailover, stored.connections.count >= 2 else {
            failovers[stored.id] = nil
            failoverStartOverrides[stored.id] = nil
            return nil
        }
        let signature = HostFailover.Signature(stored)
        var startingAt = failoverStartOverrides.removeValue(forKey: stored.id)
        if let existing = failovers[stored.id] {
            if !existing.signature.needsRebuild(for: signature) {
                for id in existing.signature.replacedIdentities(in: signature) { existing.engine.resetIdentityBlock(of: id); existing.health[id] = nil }
                existing.signature = signature
                if let startingAt {
                    existing.engine = existing.rebuiltEngine(for: stored, startingAt: startingAt, unpaired: unpairedConnections(of: stored))
                    existing.health = [:]
                }
                return existing
            }
            // 設定變了(重新確認、換了身分):重建並清掉被擋下的組,但不打斷正在用的那條。
            startingAt = startingAt ?? existing.engine.active
        }
        let created = HostFailover(host: stored, startingAt: startingAt, unpaired: unpairedConnections(of: stored), now: Date())
        failovers[stored.id] = created
        return created
    }

    /// 沒有權杖的 HTTPS 與中繼組不能當換路的目標(SSH 組由橋接自動配對,不受影響)。
    private func unpairedConnections(of stored: HostConfiguration) -> Set<ConnectionID> {
        let tokens = hostService.tokens
        return Set(
            stored.connections.filter { entry in
                entry.connection.method.usesHostService && ((try? tokens.deviceToken(for: stored.id, connection: entry.id)) ?? nil) == nil
            }.map(\.id))
    }

    /// 實際用來連線的設定:備援開著時是引擎選的那組當成「目前使用」,否則就是存下的設定。只改記憶體裡的副本,不存檔、不同步。
    private func effectiveConfiguration(_ stored: HostConfiguration) -> HostConfiguration {
        guard let failover = failover(for: stored) else { return stored }
        return stored.selectingConnection(failover.engine.active)
    }

    /// 一個撥號事件加上它所屬的連線實例(`epoch`:每次建立連線遞增,舊連線晚到的事件靠它辨識)。
    struct DialEnvelope: Sendable {
        var slot: ConnectionSlot
        var epoch: Int
        var event: DialEvent
    }

    /// 為剛建立的連線交出撥號事件的送出端:登記這一組的新 `epoch`(同一組換路再回來時,舊連線晚到的事件不會被當成新連線的)。
    /// 送出端只做同步的 `yield`(依呼叫順序進同一條 stream),由唯一的消費者依序處理,所以事件不會亂序。
    package func makeDialEventSink(for slot: ConnectionSlot) -> @Sendable (DialEvent) -> Void {
        startDialEventConsumer()
        nextDialEpoch += 1
        let epoch = nextDialEpoch
        dialEpochs[slot] = epoch
        let continuation = dialChannel.continuation
        return { event in continuation.yield(DialEnvelope(slot: slot, epoch: epoch, event: event)) }
    }

    private func startDialEventConsumer() {
        guard dialConsumer == nil else { return }
        let stream = dialChannel.stream
        dialConsumer = Task { @MainActor [weak self] in
            for await envelope in stream {
                guard let self else { return }
                self.receive(envelope)
            }
        }
    }

    private func receive(_ envelope: DialEnvelope) {
        defer { processedDialEvents += 1 }
        guard dialEpochs[envelope.slot] == envelope.epoch else { return }
        handleDialEvent(envelope.event, hostID: envelope.slot.host, connection: envelope.slot.connection)
    }

    /// 撥號事件(spec #1494):連線層直接說「這組連上、連不上、卡住、掉線」,各組一份 `PathHealth` 判斷,引擎只決定換誰。
    /// 不是現在用的那組(換路前舊連線晚到的事件)、備援沒開的主機一律忽略。`package` 讓測試直接推事件。
    package func handleDialEvent(_ event: DialEvent, hostID: UUID, connection: ConnectionID) {
        guard let stored = hosts.first(where: { $0.id == hostID }), let failover = failover(for: stored),
            failover.engine.active == connection
        else { return }
        let now = Date()
        var reason = "connect_failed"
        var decision: ConnectionFailoverEngine.Decision = .stay
        if case .dropped = event {
            // 連上過的連線掉了 = 重新建立連線:依 ADR-0033 回優先序第一組;掉的就是第一組時進入「接回中」(由 PathHealth 處理)。
            reason = "connection_lost"
            decision = failover.engine.noteConnectionLost(now: now)
            if case .switched = decision {
                failover.health = [:]
            } else {
                _ = failover.health[connection, default: PathHealth()].note(event)
            }
        } else {
            guard let verdict = failover.health[connection, default: PathHealth()].note(event) else { return }
            switch verdict {
            case .up:
                if failover.noneAvailable {
                    failover.noneAvailable = false
                    failoverRevision += 1
                }
            case .down:
                if case .dialStalled = event { reason = "stuck" }
            case .unusable(let failure):
                switch failure {
                case .identityMismatch: reason = "identity_mismatch"
                case .relayLimit: reason = "relay_limit"
                case .needsPairing: reason = "needs_pairing"
                }
            }
            decision = failover.engine.note(verdict, now: now)
            if case .switched = decision { failover.health = [:] }
        }
        applyFailover(decision, hostID: hostID, failover: failover, reason: reason)
        failoverRevision += 1
    }

    private func applyFailover(_ decision: ConnectionFailoverEngine.Decision, hostID: UUID, failover: HostFailover, reason: String) {
        switch decision {
        case .stay: return
        case .noneAvailable:
            failover.noneAvailable = true
        case .switched(let to, let from):
            failover.generation += 1
            failover.switchedAutomatically = reason != "switch_back"
            failover.noneAvailable = false
            guard let stored = hosts.first(where: { $0.id == hostID }) else { return }
            let target = stored.selectingConnection(to)
            let origin = stored.selectingConnection(from)
            diagnosticEvents.record(.relay(
                host: Self.diagnosticLabel(of: target), code: "failover_switched", stage: nil, reason: reason, wire: nil, value: nil,
                fields: [
                    "from": Self.transportCode(of: origin).rawValue, "to": Self.transportCode(of: target).rawValue,
                    "transport": Self.transportCode(of: target).rawValue,
                ]))
            // 舊連線關閉、換成新那組重建(退避與計次都屬於各自的連線,所以換路後從頭開始)。
            // 全部連不上時,繞回來的換路要先等 `switchDelay`(5 秒起倍增、上限 60 秒):新連線的退避從頭算,不節流兩組會輪流狂撥(中繼還耗額度)。
            // 等待期間舊連線晚到的撥號事件因「不是現在用的那組」而被丟掉。
            let delay = failover.engine.switchDelay
            let generation = failover.generation
            if delay > .zero {
                let sleep = sleep
                Task { @MainActor [weak self, weak failover] in
                    try? await sleep(delay)
                    guard let self, let failover, failover.generation == generation, self.failovers[hostID] === failover else { return }
                    self.rebuildForFailover(hostID)
                }
            } else {
                rebuildForFailover(hostID)
            }
        }
    }

    private func rebuildForFailover(_ hostID: UUID) {
        connections.drop(hostID)
        members[.host(hostID)] = nil
        rebuildMembers()
        agentList.retryNow()
        failoverRevision += 1
    }

    /// 只改這支裝置的連線方式設定(順序、備援開關):存起來、更新清單,不重連。
    private func commitLocalConnectionChange(_ updated: HostConfiguration) throws {
        // 連線中途改備援設定、順序:不打斷正在用的那條,引擎從現在用的那組接手(掉線後才從頭試)。
        let live = failovers[updated.id]?.engine.active ?? hosts.first(where: { $0.id == updated.id })?.currentConnectionID
        let wasConnected = switch agentList.list(for: .host(updated.id))?.phase {
        case .loaded, .herdrNotReady: true
        case .loading, .failed, nil: false
        }
        try store.save(updated)
        replaceHost(updated)
        failovers[updated.id] = nil
        if updated.automaticFailover, let live {
            failoverStartOverrides[updated.id] = live
            if let created = failover(for: updated) {
                if wasConnected {
                    created.engine.note(.up, now: Date())
                    created.health[created.engine.active] = { var h = PathHealth(); _ = h.note(.connected); return h }()
                }
            }
        }
        failoverRevision += 1
    }

    private func replaceHost(_ updated: HostConfiguration) {
        guard let index = hosts.firstIndex(where: { $0.id == updated.id }) else { return }
        hosts[index] = updated
    }
}

/// 連線方式頁的一列(順序即優先序)。
public struct HostConnectionRow: Identifiable, Equatable, Sendable {
    public var id: ConnectionID
    public var method: HostConfiguration.ConnectionMethod
    /// 位址(中繼沒有位址是空字串)。
    public var detail: String
    public var isCurrent: Bool
}

/// 一台主機能不能開通知。
public enum HostPushSupport: Equatable, Sendable {
    case supported
    /// Demo 主機與示範主機。
    case demoHost
    /// 這支裝置還沒配對的 HTTPS 主機(例如主機同步帶來的,#295):配對後就能開。
    case needsPairing
    /// 這台主機沒有推播外掛安裝(例如 HTTPS 主機取不到主機服務連線)。
    case unsupported
    /// HTTPS 主機要這版以上的主機服務代裝外掛;附依已安裝版本的更新指令。
    case needsHostService(version: String, update: HostServiceUpdateCommands)
}

@MainActor
extension [HostPush] {
    /// 已開啟通知的主機名稱(依列表順序)。
    public var notifyingHostNames: [String] {
        // `&&` 的右邊是 nonisolated autoclosure,不能讀 main actor 的 state。
        filter { hostPush in
            guard hostPush.support == .supported else { return false }
            return hostPush.model.state == .on
        }.map(\.name)
    }
}

/// 點通知後開了什麼。
public enum PushDestination: Equatable, Sendable {
    /// 開了這個 Agent 的聊天。
    case chat(ChatRoute)
    /// 要開這台主機的「主機服務」子頁(主機服務通知,#1146、ADR-0029);設定 tab 路徑是 [主機詳細頁, 主機服務]。
    case hostService(UUID)
    /// 每日通知上限通知(#675):開帳號頁(今日上限在帳號頁「通知裝置」區,ADR-0028)。
    case accountNotifications
    /// 主機離線／已恢復(#707):開那台主機的詳細頁(不是連線設定編輯器,#1146、ADR-0029)。
    case hostPage(UUID)
    /// 方案用量通知(#794):開所有主機用量頁。
    case allUsage
    /// 新裝置待核准通知(#1016):收起畫面回聊天,由最上層的核准提示開出那台主機的核准畫面。
    case deviceApproval(UUID)
}

/// 一台主機的推播開關(帳號頁「通知」區塊的一列)。
public struct HostPush: Identifiable {
    public let host: HostSelection
    public let name: String
    public let icon: HostIcon
    public let support: HostPushSupport
    /// HTTPS 主機：由主機服務代裝外掛(不是 SSH)。
    public let installsViaHostService: Bool
    /// HTTPS 主機回報的主機服務版本(還沒連上、看不懂或 SSH 主機是 `nil`);較新的通知種類依它判斷能不能選(#311)。
    public var hostServiceVersion: HostServiceVersion? = nil
    public var isReadOnly: Bool = false
    public let model: PushModel

    public var id: HostSelection { host }

    /// 這台主機能不能送測試通知:HTTPS 主機要主機服務夠新(版本還不知道就先不提供)。
    public var supportsTestNotification: Bool {
        guard installsViaHostService else { return true }
        return hostServiceVersion.map { $0 >= HostServiceRequirement.minimumVersion } ?? false
    }
}

/// 經主機服務送測試通知(#328、`push.test`);每次才讀這支裝置的推播 id。
struct HostServicePushTestSender: PushTestNotificationSending {
    let service: PushService
    let connection: HTTPSHostConnection
    let hostName: String

    func sendTest(hostID: String) async throws {
        let deviceID = try await service.device().id
        try await HostServicePushTestNotifier(connection: connection, deviceID: deviceID, hostName: hostName).send()
    }
}

extension PushService {
    /// 這支裝置經主機服務的推播外掛安裝(HTTPS 主機與 SSH 主機的橋接,#783)。
    public func hostServiceInstaller(connection: HTTPSHostConnection) -> any PushPluginInstalling {
        installer { HostServicePushPluginInstaller(connection: connection, deviceID: $0) }
    }
}

/// 一台主機的主機設定(#274):在主機頁下方，作用在那台主機。
@MainActor
public struct HostSettings: Equatable {
    public let youShouldKnow: YouShouldKnowModel?

    public nonisolated static func == (lhs: HostSettings, rhs: HostSettings) -> Bool {
        lhs.youShouldKnow === rhs.youShouldKnow
    }
}


/// 設定 tab 的主機詳細頁(#392):目前選取主機的狀態與各區塊要不要出現。
public struct HostOverview: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// 範例主機:不連任何電腦。
        case demo
        case connecting
        case online
        /// 線上,但這支裝置以唯讀權杖配對:不能送出或回答。
        case readOnly
        /// 讀不到(主機離線或不在 Tailscale 上);`lastConnected` 是最後一次讀到的時間。
        case offline(message: String, lastConnected: Date?)
        /// HTTPS 主機在這支裝置還沒有裝置權杖。
        case needsPairing
        /// 主機同步改了位址或 host key(#572):使用者重新確認前不連線。
        case needsReconfirmation
        /// herdr 低於 0.9.5。
        case herdrTooOld(version: String)
        /// 連得上,但 herdr 還沒準備好(#1580):不是離線。
        case herdrNotReady(HerdrUnreadiness)
    }

    /// 主機回報的工具清單;主機不能查詢或還沒讀到是 `nil`。
    package var reportedADEs: [ADEStatus]?
    /// 工具清單還沒讀到、也沒有理由照連線狀態推:畫面不下結論。
    package var adesAreKnown = true
    package var adeReadFailed = false
    /// herdr 沒好但別的工具能用時,`status` 是可用的,原因記在這裡;其餘看 `status`。
    package var herdrUnreadiness: HerdrUnreadiness?
    /// 主機上已設定的其他對話來源(herdr 以外)與狀態;沒設定是空陣列(#1603)。
    package var sources: [AgentSourceStatus] = []
    /// `sources` 是不是現在讀得到的狀態;連線中、離線時留著的是上次讀到的。
    package var sourcesAreCurrent: Bool {
        switch status {
        case .demo, .online, .readOnly, .herdrTooOld, .herdrNotReady: true
        case .connecting, .needsPairing, .needsReconfirmation, .offline: false
        }
    }
    /// 連不上時的分段診斷(與新增主機、編輯主機的連線失敗畫面同一份來源);不是離線或讀不到錯誤時 `nil`。
    package var offlineDiagnosis: ConnectionDiagnosis?
    public var host: HostSelection
    public var name: String
    public var icon: HostIcon
    public var status: Status
    /// 這支裝置是唯讀。狀態可能是別的值(例如 herdr 還沒好),畫面一律讀這裡,不比 `status`。
    package var isReadOnlyDevice: Bool
    /// 連線方式;範例主機是 `nil`。
    public var connection: HostConfiguration.ConnectionMethod?
    /// 主機上 herdr 回報的版本(讀到快照之後)。
    public var herdrVersion: String?
    /// HTTPS 主機的主機服務位址。
    public var address: String?
    /// 已存且已確認的主機(HTTPS 與 SSH 橋接):主機服務版本、更新與已配對裝置。
    public var showsHostService: Bool
    public var showsLoginShell: Bool
    /// You should know 與用量擷取。
    public var hasHostSettings: Bool
    /// 已存的主機(可編輯、移除);範例主機不是。
    public var isSaved: Bool
    /// 自動備援的說明(備援中、已改用某組、被跳過的連線方式);沒開自動備援或沒有可說的是 `nil`(#1271)。
    public var failoverNote: FailoverNote?
    /// 連不上時已試過幾種連線方式(備援引擎從上次連上以來換過幾組;沒開自動備援是 `nil`,只有一組不顯示次數)。
    package var triedConnectionCount: Int?

    /// 狀態卡上關於自動備援的說明。名稱是白話的連線方式名稱(Tailscale、SSH、Relay Mode)。
    public struct FailoverNote: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// 備援中:前面的連線方式連不上,改用後面那組(GLOSSARY「備援中」)。
            case failedOver
            /// 使用者自己指定了非第一組,不算備援。
            case manual
        }

        public var kind: Kind?
        public var currentName: String
        public var preferredName: String
        /// 提醒:被跳過的組、無從比對身分、沒有可用的組。
        public var notices: [String]
        /// 切回按鈕只在備援中出現。
        public var canSwitchBack: Bool { kind == .failedOver }
    }

    /// 備援中或已改用 X 的附註(#1270):來自備援引擎的說明(`failoverNote.kind`),兩者分開。
    package var connectionMarker: ConnectionBadge.Marker? {
        switch failoverNote?.kind {
        case .failedOver: .failedOver
        case .manual: .switched
        case nil: nil
        }
    }

    /// 主機清單列的連線方式標示(圖示、文字、VoiceOver)。
    package var connectionBadge: ConnectionBadge? {
        ConnectionBadge(method: connection, status: status, marker: connectionMarker, triedCount: triedConnectionCount)
    }

    /// 狀態卡要不要畫骨架(#496):只有「第一次連線、還沒讀到任何內容」才畫;重連時(已有 herdr 版本)保留最後已知的內容。
    public var showsSkeleton: Bool { status == .connecting && herdrVersion == nil }
}

/// 偵測主機上的 Agent 失敗(HTTPS 主機讀不到 herdr 快照)。
enum HostAgentDetectionError: Error {
    case unavailable
}


/// 切換連線方式後主動探測新連線的結果(#1211)。
public enum ConnectionProbeResult: Sendable {
    case connected
    /// 連不上:附白話原因(`HostErrorText`)。不自動換回舊連線。
    case failed(DisplayedError)
}

extension HostConfiguration.ConnectionMethod {
    /// 畫面用的白話名稱(狀態卡的連線方式行也用這組字)。
    var plainName: String {
        switch self {
        case .tailscaleSSH: String(localized: "Tailscale (SSH)")
        case .https: String(localized: "Tailscale (Secure Connection)")
        case .openSSH: String(localized: "SSH")
        case .relay: String(localized: "Relay Mode")
        }
    }
}

/// 撥號事件的 stream 與 continuation(HostsModel 一份);`deinit` 時結束它,消費者隨之結束。
private final class DialChannel: Sendable {
    let stream: AsyncStream<HostsModel.DialEnvelope>
    let continuation: AsyncStream<HostsModel.DialEnvelope>.Continuation

    init() {
        (stream, continuation) = AsyncStream.makeStream(of: HostsModel.DialEnvelope.self)
    }

    deinit { continuation.finish() }
}
