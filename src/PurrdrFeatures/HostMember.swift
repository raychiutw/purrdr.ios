import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH
import SwiftUI

/// 成員建立畫面 model 時用的清單與全 app 共用狀態(#564、#759):主機清單的事直接問名冊物件,
/// 剩下的閉包只讀全 app 共用的設定;成員不持有 `HostsModel`,也不回頭問清單。
@MainActor
struct HostMemberEnvironment {
    /// 主機名冊:名稱、啟用的 Agent(#477)、是不是已存主機。
    var roster: HostRoster
    /// 各主機的離線佇列(#301)。
    var offlineQueues: HostOfflineQueues
    /// 所有主機合併的列表(離開期間摘要要它的上次離開時間)。
    var agentList: MergedAgentListModel
    /// 所有主機共用的對話快取存放處(成員加上主機身分才存取)。
    var conversationCache: any ConversationCache = InMemoryConversationCache()
    var haptics: @MainActor () -> any Haptics = { SilentHaptics() }
    /// 請求卡剛換上來暫不收回答用的時鐘(#1705);`nil` 不擋(測試、UI 測試)。
    var answerHoldSleep: Sleep?
    /// 送 VoiceOver 公告(#1593:回答送出後卡片收掉,要有等效通知);測試換成記錄用的替身。
    var announce: @MainActor (AttributedString) -> Void = { AccessibilityNotification.Announcement($0).post() }
    var attachmentStore: any AttachmentStore = FileAttachmentStore.app()
    var trafficMeter: @MainActor () -> TrafficMeter? = { nil }
    /// 新增聊天／續接的步驟耗時(#635)。
    var operationTimings: @MainActor () -> OperationTimingSink? = { nil }
    /// 診斷事件的入口(讀對話失敗、作答結果;Console 與操作記錄)。
    var diagnosticEvents: @MainActor () -> DiagnosticEvents = { .discarding }
    var publicModelCatalog: (any PublicModelCatalogFetching)?
    var reviewPrompt: @MainActor () -> ReviewPrompt? = { nil }
    var usageDisplay = UsageDisplaySetting()
    var hostConsent: any HostWriteConsentStore = InMemoryHostWriteConsentStore()
    /// 各主機的檔案管理開關、同意與「之後再說」(#1136)。
    var fileManagementSettings: any FileManagementSettingsStoring = InMemoryFileManagementSettings()
    /// 各主機的提問草稿存放(ADR-0020、#807):每台主機各自一個資料夾(`pruneDrafts` 只清這台看板上沒有的草稿);`nil` 是不存(測試、Demo)。
    var questionDrafts: @MainActor (HostSelection) -> (any QuestionDraftStoring)? = { _ in nil }

    /// 沒有接上主機清單的成員(測試只看能力組時用):名冊是空的,畫面 model 工廠回傳的內容沒有意義。
    static var inert: HostMemberEnvironment {
        HostMemberEnvironment(
            roster: HostRoster(store: EphemeralHostStore(), hostIcons: InMemoryHostIconStore(), companions: []),
            offlineQueues: HostOfflineQueues(store: InMemoryOfflineQueueStore()), agentList: MergedAgentListModel())
    }
}

/// 列表上一台主機的連線與 model:各自的通道、herdr client、列表、列操作、草稿、推播開關、「You should know」註記。
/// 這台主機的畫面 model 由成員自己建(`HostMember+Screens.swift`)。
@MainActor
package final class HostMember {
    let host: HostSelection
    /// 只有 SSH 才有的功能(登入 Shell、推播外掛、資料夾…)用;上層功能的 client 經主機連線建立。
    let channel: any HostChannel
    let client: HerdrClient
    let transcripts: TranscriptReader
    let terminals: PaneTerminalClient
    let list: AgentListModel
    let actions: WorkspaceActionsModel
    /// 輸入列草稿：離開聊天保留、重開 app 不保留(行為規格 F6.2)。每台主機一份(pane id 在每台主機都會重複)。
    let drafts = DraftStore()
    /// 這台主機的推播開關;這台主機的靜音改變時改寫它上面的靜音清單。
    let push: PushModel
    /// 這台主機的「You should know」註記(#23)。
    let youShouldKnow: YouShouldKnowModel
    /// 聊天裡圖片卡片的縮圖(#225)與點開的檔案(#228),這台主機的聊天共用一份快取。
    let agentFiles: AgentFileLoads
    /// 聊天附加的圖片與檔案上傳到主機(#286)。
    let uploader: any HostUploading
    /// 變更頁的唯讀 git 讀取(#310)。
    let gitChanges: any GitChangesReading
    /// 各 session 的 status line 狀態(#388):經主機服務的 `usage.session_context`(Claude 與 Antigravity 同一個,#793)。
    let sessionStatus: any ClaudeSessionStatusReading
    /// 主機上的 Send When Done 佇列(#305);只有 HTTPS 主機(主機服務)有，其他是 `nil`。
    let sendWhenDoneHost: (any SendWhenDoneHosting)?
    /// 這台主機的 Agent 請求(手機核准,#762);只有經主機服務的連線(HTTPS 與 SSH 橋接)有，其他是 `nil`。
    let agentRequests: AgentRequestsModel?
    /// 這台主機的新裝置核准請求(#904);只有經主機服務的連線有，其他是 `nil`。
    let deviceApprovals: DeviceApprovalsModel?
    /// 這台主機的能力組(adapter 交出,含每項沒有的原因)。
    let capabilities: HostCapabilities
    /// 檔案 tab 的閘門(#1134):看主機服務的檔案管理能力;成員重建時一起丟掉。
    let fileManagementGate: FileManagementGate
    /// 檔案 tab 預覽下載的快取資料夾(#1137)。
    let filesBrowseDirectory: URL
    /// 這台主機的檔案管理開關(#1136):每台主機只建一次;撥動後重新判斷檔案 tab 的閘門。
    private(set) lazy var fileManagementSwitch = FileManagementSwitchModel(
        store: environment.fileManagementSettings, hostKey: host.storedValue,
        isReadOnly: { [state] in state.readOnly.isReadOnly }, didChange: { [fileManagementGate] in Task { await fileManagementGate.refresh() } })
    /// 聊天檔案卡片的「在檔案中顯示」資料來源(#1142):閘門狀態加允許的根目錄;成員重建時一起丟掉。
    private(set) lazy var revealInFilesSource = RevealInFilesSource(
        gate: fileManagementGate, reader: capabilities.hostServiceConnection.value)
    let environment: HostMemberEnvironment
    /// 這台主機的連線方式性質(經不經主機服務、怎麼偵測 Agent):由建立成員的一側依 adapter 交進來。
    let traits: HostAdapterTraits
    /// 這台主機的狀態(配對、版本、唯讀;#669):由主機清單建立、存檔重建成員時沿用同一份。
    let state: HostState
    /// 這台主機提供 You should know 等要主機通道的設定(#730;HTTPS 主機沒有主機通道,不提供)。
    var offersMachineSettings: Bool { capabilities.machineSettings.value != nil }
    /// 這台主機的登入 Shell 記憶(purrdr.host#208):離開畫面後 shell 還在主機上,下次進來接回同一個;成員重建時一起丟掉。
    let loginShellSlot = LoginShellSlot()
    /// 這台主機的 Agent 整合(#828):設定頁、新增聊天、聊天卡片共用一份,成員重建時一起丟掉。
    var agentIntegration: AgentIntegrationModel?
    /// 這台主機的 herdr 準備(#1580):新增主機引導與主機頁共用一份。
    var herdrSetup: HerdrSetupModel?
    var herdrUpdate: HerdrRemoteUpdateModel?
    var adeStatus: ADEStatusModel?
    /// 對話來源能新增什麼(#1712)。
    var creationCatalog: CreationCatalogModel?
    /// 在對話來源新增的表單(結果不明的要留著);`HostsModel` 依主機保存,成員重建仍是同一份。
    var creationForms = CreationForms()
    /// 這台主機目前的成員:表單留得比成員久,連線要向目前的成員拿。
    var currentMember: (@MainActor () -> HostMember?)?
    /// 剛建立的聊天:列表可能還沒出現。
    var createdPaneIDs: Set<String> = []

    /// 成員只依能力組建立畫面 model(#563):不看連線方式;`connectionForErrorText` 只用來寫連不上時的說明。
    init(
        host: HostSelection, hostID: String, capabilities: HostCapabilities, preferences: any ChatPreferencesStore, push pushService: PushService?,
        environment: HostMemberEnvironment = .inert, state: HostState = HostState(), traits: HostAdapterTraits = .ssh,
        approvalClaims: DeviceApprovalClaims = .none, connectionForErrorText: HostConfiguration.Connection? = nil
    ) {
        self.host = host
        self.state = state
        self.traits = traits
        self.environment = environment
        let channel = capabilities.channel
        self.channel = channel
        self.capabilities = capabilities
        let fileManagementSettings = environment.fileManagementSettings
        let fileManagementKey = host.storedValue
        fileManagementGate = FileManagementGate(
            reader: capabilities.hostServiceConnection.value, isSwitchedOn: { fileManagementSettings.isOn(hostKey: fileManagementKey) })
        uploader = capabilities.uploads
        gitChanges = capabilities.git
        sendWhenDoneHost = capabilities.sendWhenDone.value
        let requestHost: (any AgentRequestHosting)? = capabilities.agentRequestHost ?? capabilities.hostServiceConnection.value
        agentRequests = requestHost.map { AgentRequestsModel(
                host: $0, draftStore: environment.questionDrafts(host), hostSettingsURL: TopNavigationModel.settingsURL(for: host),
                haptics: environment.haptics,
                announceSent: { [announce = environment.announce] in
                    // 高優先權:卡片收掉時的焦點移動不該打斷這句。
                    var message = AttributedString(String(localized: "Reply sent"))
                    message.accessibilitySpeechAnnouncementPriority = .high
                    announce(message)
                },
                answerHoldSleep: environment.answerHoldSleep)
        }
        deviceApprovals = capabilities.hostServiceConnection.value.map { DeviceApprovalsModel(host: $0, claims: approvalClaims) }
        let connection = capabilities.connection
        client = HerdrClient(connection: connection)
        transcripts = TranscriptReader(connection: connection)
        terminals = PaneTerminalClient(connection: connection)
        let list = AgentListModel(client: client, transcripts: transcripts, host: host, connection: connectionForErrorText)
        self.list = list
        actions = WorkspaceActionsModel(client: client, preferences: preferences, refresh: { await list.load() })
        let installer = pushService.flatMap { service in capabilities.pushInstaller.value.map { $0(service) } }
        // 測試通知(#328):adapter 決定這台主機有沒有、怎麼送。
        let testSender = pushService.flatMap { service in capabilities.pushTestSender.value.map { $0(service) } }
        let push = PushModel(
            service: pushService, hostID: hostID == HostsModel.demoID ? nil : hostID, installer: installer, testSender: testSender
        ) {
            preferences.load().muted
        }
        push.diagnosticEvents = environment.diagnosticEvents()
        self.push = push
        // 連上這台主機(建立成員)時,推播開著就檢查外掛版本(#432;有頻率上限，失敗不打擾)。
        if push.state == .on { Task { await push.updatePluginIfNeeded() } }
        actions.mutedChanged = { muted in Task { await push.syncMuted(muted) } }
        sessionStatus = capabilities.sessionStatus
        // 檔案 tab 預覽下載的資料夾(#1137):在這台主機的下載資料夾底下,刪除主機時一起清。
        filesBrowseDirectory = AgentFileLoads.defaultDownloadDirectory
            .appending(path: hostID, directoryHint: .isDirectory).appending(path: "browse", directoryHint: .isDirectory)
        // 點開的檔案依主機分資料夾，刪除主機時一起清(#228)。
        agentFiles = AgentFileLoads(
            fetcher: capabilities.files,
            downloadDirectory: AgentFileLoads.defaultDownloadDirectory.appending(path: hostID, directoryHint: .isDirectory))
        youShouldKnow = YouShouldKnowModel(
            host: capabilities.youShouldKnow.value ?? UnavailableYouShouldKnow(), hostID: hostID, consent: capabilities.consent)
        list.updates.onAgentSourcesAppeared = { [weak self] in self?.registerForSourcePushes() }
    }

    /// 最近一次連線建立後的一次性清理(主題參考檔 #1347、Codex 啟動器 #1484);測試等它做完。
    private(set) var connectionCleanups: Task<Void, Never>?
    /// 恢復連線後重讀工具清單的那一次。
    private(set) var toolReread: Task<Void, Never>?

    /// 最近一次推播裝置登記(#1604);測試等它做完。
    private(set) var pushRegistration: Task<Void, Never>?

    /// 最近一次升級登記(#1488);測試等它做完。
    private(set) var activationRegistration: Task<Void, Never>?
    /// 已有進行中的登記就不再開新的。
    private var isRegisteringActivations = false

    /// 每次連線建立後呼叫:升級後第一次連上新版主機服務時登記本機啟用清單(每台主機只做一次,見 `AgentActivationRegistration`)。
    func registerActivations(
        hostKey: String, enabled: @escaping @MainActor () -> Set<AgentID>, store: any AgentRegistrationStoring,
        onFailure: @escaping @MainActor () -> Void = {}
    ) {
        guard !isRegisteringActivations, !store.isRegistered(hostKey: hostKey), let connection = capabilities.hostServiceConnection.value else { return }
        let registration = AgentActivationRegistration(
            hostKey: hostKey, activation: connection, advertises: { await connection.hostAdvertises(.agentActivation) },
            isReadOnly: readOnlyProbe(),
            enabled: enabled, store: store, onFailure: onFailure)
        isRegisteringActivations = true
        activationRegistration = Task { [weak self] in
            await registration.run()
            self?.isRegisteringActivations = false
        }
    }

    /// 每次連線建立後呼叫:背景清除舊版 app 留下的東西;唯讀以這次連線讀到的為準並記下(只讀一次,各清理共用)。
    func connectionEstablished() {
        rereadFailedTools()
        registerForSourcePushes()
        let cleaners = capabilities.leftoverClearers
        guard !cleaners.isEmpty else { return }
        connectionCleanups = Task {
            await HostLeftoverCleanup.runAll(cleaners, isReadOnly: readOnlyProbe())
        }
    }

    /// 連不上時讀失敗的工具清單:主機好了就重讀,不等畫面輪詢。
    private func rereadFailedTools() {
        guard let adeStatus, adeStatus.lastReadFailed else { return }
        adeStatus.connectionRestored()
        toolReread = Task { await adeStatus.refresh() }
    }

    /// 有回報其他來源的主機:背景登記這支裝置的推播 id(#1604)。沒有來源、沒開通知或唯讀都不送。
    private func registerForSourcePushes() {
        guard !list.updates.agentSources.isEmpty, push.state == .on else { return }
        let isReadOnly = readOnlyProbe()
        pushRegistration = Task { [push] in
            guard (try? await isReadOnly()) == false else { return }
            await push.registerForSourcePushes()
        }
    }

    /// 讀這次連線的唯讀狀態並記進 `HostState`(登記啟用與連線後清除共用)。
    private func readOnlyProbe() -> @MainActor () async throws -> Bool {
        let herdrClient = self.client
        let hostState = self.state
        return {
            let isReadOnly = try await herdrClient.isReadOnlyDevice()
            hostState.readOnly.replace(isReadOnly: isReadOnly)
            return isReadOnly
        }
    }
}
