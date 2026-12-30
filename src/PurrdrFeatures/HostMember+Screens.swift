import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
#if canImport(UIKit)
import UIKit
#endif

/// 一台主機的畫面 model 工廠(#564):畫面 model 作用在哪台主機,就向那台主機的成員要。
/// 清單或全 app 共用的狀態經 `environment` 取得。
extension HostMember {
    /// 這台主機的對話快取(key 加上主機身分)。
    var conversationCache: any ConversationCache {
        HostScopedConversationCache(base: environment.conversationCache, scope: host.storedValue)
    }

    /// 這個 Pane 的終端機 model(標題;是不是其他對話來源的)。
    package func terminal(paneID: String, title: String, isSourceTerminal: Bool) -> PaneTerminalModel {
        PaneTerminalModel(
            client: terminals, paneID: paneID, title: title, isSourceTerminal: isSourceTerminal, fontSizeStore: UserDefaultsTerminalFontSizeStore(),
            systemFontSize: TerminalFontSize.footnotePoints, statusBarPreferences: UserDefaultsTerminalStatusBarPreferenceStore(),
            sourceUpdates: isSourceTerminal ? list.updates : nil)
    }

    /// 這台主機的登入 Shell(標題是主機名稱;Demo 主機是回顯的 shell)。
    /// 主機服務有 `login_shell` 時經主機服務(離開畫面只放開、回來接上同一個,記在 `loginShellSlot`),否則是 SSH 的 PTY。
    package func loginShell() -> LoginShellModel {
        LoginShellModel(
            channel: channel, title: environment.roster.name(of: host), shells: capabilities.hostServiceConnection.value,
            slot: loginShellSlot, fontSizeStore: UserDefaultsTerminalFontSizeStore(),
            systemFontSize: TerminalFontSize.footnotePoints)
    }

    /// 這台主機的檔案瀏覽(從家目錄開始);壓得小的檔案以 gzip 傳輸。
    package func folderBrowser() -> FolderBrowserModel {
        // 單檔上限放寬到硬上限;直連與中繼的實際上限與提示由 `FileTransferModel` 依 `HostFileTransferPolicy` 先判斷(#1138)。
        let folders = HostFolders(
            transport: capabilities.folderUploader, deflate: SystemDeflate(), maximumSize: HostFileTransferPolicy.absoluteMaximum)
        // 主機檔案管理(#1137):檔案 tab 只有閘門通過(主機服務宣告 `file_management`)才進得來,清單與預覽走 `files.*`;
        // 沒有主機服務連線的組合退回原本的資料夾清單,沒有預覽與允許的根目錄。
        let files = capabilities.hostServiceConnection.value
        let model = FolderBrowserModel(
            listing: files.map { HostFilesFolderListing(files: $0) } ?? capabilities.folderListing.value ?? UnavailableFolderListing(),
            folders: folders, hostName: environment.roster.name(of: host),
            files: files, downloader: files.map { HostFileManagementDownloader(files: $0, directory: filesBrowseDirectory, usesHostChunkLimit: true) },
            operations: files, isReadOnly: { [state] in state.readOnly.isReadOnly },
            transferSetup: FileTransferSetup(
                downloader: files.map {
                    HostFileManagementDownloader(
                        files: $0, directory: filesBrowseDirectory, maximumBytes: HostFileTransferPolicy.absoluteMaximum,
                        usesHostChunkLimit: true)
                },
                route: transferRoute))
        // 文字檔編輯(#1140):唯讀裝置不提供。
        // 編輯上限優先用 `files.roots` 回報的 `limits.textMaximumBytes`,還沒讀到才退回常數。
        model.textEditing = files.map {
            TextEditingCoordinator(
                editor: $0, isReadOnly: { [state] in state.readOnly.isReadOnly },
                hostTextMaximumBytes: { [weak model] in
                    guard case .loaded(let roots)? = model?.allowedFolders else { return nil }
                    return roots.limits.textMaximumBytes
                })
        }
        return model
    }

    /// 檔案傳輸走哪條路的大小規則(#1138):中繼模式主機走中繼,其餘(含 Demo)直連。
    private var transferRoute: HostFileTransferPolicy.Route {
        guard case .host(let id) = host, let method = environment.roster.configuration(for: id)?.connectionMethod else { return .direct }
        return HostFileTransferPolicy.Route(method)
    }

    /// 把文字放進這台主機某個聊天的輸入框(草稿):新增聊天沒送出的第一則訊息(#272)。
    package func keepDraft(_ text: String, paneID: String) {
        drafts.save(text, chatKey: paneID, session: nil)
    }

    /// 這台主機上某個 Agent 的對話 model(列表看到的 session)。非選取中主機的聊天在標題列帶主機名(#44)。
    package func conversation(_ route: ChatRoute, sessionID: String?) -> ConversationModel {
        let environment = environment
        let host = host
        let model = ConversationModel(
            client: client, transcripts: transcripts, paneID: route.paneID, knownSessionID: sessionID,
            // 列表已有這個 pane 的 Agent:快取用它的對話鍵;找對話檔與讀主機狀態並行(#661)。
            knownAgent: list.updates.snapshot?.agents.first { $0.paneID == route.paneID },
            awaitsNewAgent: createdPaneIDs.contains(route.paneID), cache: conversationCache, drafts: drafts,
            slashDiscovery: capabilities.slashDiscovery.value,
            haptics: environment.haptics(),
            // 標題列副標一律是聊天所在主機的名稱(#270)。
            hostName: { environment.roster.name(of: host) },
            images: ComposerAttachments.Dependencies(
                uploader: uploader, store: environment.attachmentStore, videoCompressor: AVVideoCompressor(),
                isOnCellular: { [meter = environment.trafficMeter()] in meter?.currentNetwork == .cellular }),
            updates: list.updates,
            // 送出管線(#299):機密偵測在最前面(#302,只在本機判斷),離線時排進這台主機的離線佇列(#301)。
            sendStages: SendStages(
                secretCheck: SecretCheck(),
                offlineQueue: OfflineQueueStep(queue: environment.offlineQueues.queue(for: host))),
            // 註記屬於聊天所在的主機(#23)、圖片縮圖讀這台(#225)、變更頁讀這台的 git(#310)、
            // context 取自這台主機服務的 session 狀態(#388、#793)、
            // 離開期間摘要用上次離開的時間(#308)。
            links: ConversationModel.HostLinks(
                youShouldKnow: capabilities.youShouldKnow.value == nil ? nil : youShouldKnow, agentFiles: agentFiles, gitChanges: gitChanges,
                sessionStatusReader: sessionStatus,
                onPromptDelivered: { environment.reviewPrompt()?.promptDelivered() },
                awayStart: { environment.agentList.awayStart(for: route) },
                operationTimings: environment.operationTimings(),
                // 點進聊天的讀取量依這支裝置目前的網路類型(#656);每次讀取當下才問。
                readLimits: { TranscriptReadLimits.limits(for: environment.trafficMeter()?.currentNetwork) },
                // 讀對話失敗的原因與作答結果記進診斷(#713;橫幅本身不說原因)。
                diagnosticEvents: environment.diagnosticEvents(), agentIntegration: agentIntegrationModel(),
                // 依序送出(#892):與這台主機的離線佇列同一條。
                sendLane: environment.offlineQueues.lane(for: host),
                // 舊版 app 或其他用戶端留在主機佇列裡的訊息(#305、#1718):看得到、刪得掉。
                sendWhenDoneQueue: SendWhenDoneModel(host: sendWhenDoneHost, paneID: route.paneID)),
            // 模型目錄(#385、#783):主機快取(主機服務)→ 公開目錄 → 內建對照表。
            modelCatalog: ModelCatalogResolver(host: capabilities.modelCatalog.value, publicCatalog: environment.publicModelCatalog),
            readOnlyDevice: state.readOnly)
        model.agentRequests = agentRequests
        return model
    }

    /// 這台主機上的新增對話(#18;主機由新增聊天的主機挑選鈕決定，#245)。
    package func newChat(preselectingWorkspace workspaceID: String? = nil) -> NewChatModel {
        let folders = capabilities.folders
        let model = NewChatModel(
            launcher: NewChatLauncher(client: client, folders: folders, timings: environment.operationTimings()), folders: folders,
            agents: HostAgentSettings.newChatAgents(enabled: environment.roster.enabledAgents(on: host)),
            // HTTPS 主機服務要 0.15.0 起才有 tab.create。
            supportsExistingWorkspaces: supportsNewChatInWorkspace, integration: agentIntegrationModel())
        if let workspaceID { model.preselectWorkspace(workspaceID) }
        return model
    }

    /// 這台主機的對話來源能新增什麼(#1712):每台主機只建一次;沒有主機服務連線時沒有。
    package func creationCatalogModel() -> CreationCatalogModel? {
        if let creationCatalog { return creationCatalog }
        guard let creator = capabilities.hostServiceConnection.value else { return nil }
        let model = CreationCatalogModel(creator: creator)
        creationCatalog = model
        return model
    }

    /// 在對話來源新增專案、Bot 或群組的表單;結果不明的那一份會原樣回來。
    package func sourceCreation(kind: CreationKind, source: CreationSource) -> SourceCreationModel? {
        let sourceID = source.id
        guard let fallback = creationConnections(sourceID: sourceID) else { return nil }
        // 不能持有成員本身:表單由 `HostsModel` 保存,要跟著目前的成員。
        let currentMember = currentMember
        return creationForms.model(kind: kind, source: source) {
            SourceCreationModel(
                kind: kind, source: source,
                connect: { currentMember?()?.creationConnections(sourceID: sourceID) ?? fallback })
        }
    }

    private func creationConnections(sourceID: String) -> SourceCreationModel.Connections? {
        guard let catalog = creationCatalogModel() else { return nil }
        let connection = capabilities.connection
        // 當場新增資料夾走檔案管理(`files.mkdir`)。
        let makeFolder: (@Sendable (String) async throws -> Void)? = capabilities.hostServiceConnection.value
            .map { files in { @Sendable path in _ = try await files.filesMkdir(path: path) } }
        return SourceCreationModel.Connections(
            creator: catalog.creator, isReadOnlyDevice: { (try? await connection.isReadOnlyDevice()) == true },
            folders: capabilities.folders, makeFolder: makeFolder, folderGate: fileManagementGate,
            reload: {
                await catalog.load()
                return catalog.source(sourceID)
            })
    }

    /// 用量區(#389):面板(單一 Agent)與主機 tab(Claude 與 Codex)共用。HTTPS 主機沒有來源,整區是「等主機服務支援」。
    /// `detectsInstallation`:主機 tab 只列主機上偵測到的 Agent(Antigravity,#465);面板的 Agent 是聊天正在跑的,不偵測。
    package func usageSection(agents: [AgentID], detectsInstallation: Bool = false, account: PlanUsageAccount = .host) -> UsageSectionModel {
        // 只查、只列這台主機啟用的 Agent(#477)。其他對話來源的聊天查的是那段對話的帳號,跟這台主機啟用哪些 Agent 無關(#1712)。
        let enabled = environment.roster.enabledAgents(on: host)
        let shown = account == .host ? agents.filter { HostAgentSettings.showsUsage(of: $0, enabled: enabled) } : agents
        return UsageSectionModel(
            hostName: environment.roster.name(of: host), agents: shown, display: environment.usageDisplay, detectsInstallation: detectsInstallation
        ) { [self] agent in
            planUsageSource(for: agent, account: account)
        }
    }

    /// 這台主機的主機設定(#274):主機頁(主機清單的 ⓘ)下方的 You should know。
    /// 不是已存主機時是 `nil`;這台主機沒有的項目(HTTPS 沒有通道,#730)在 `HostSettings` 裡是 `nil`,畫面不顯示。
    package func settings() -> HostSettings? {
        guard case .host(let id) = host, environment.roster.isSaved(id) else { return nil }
        // You should know 走主機服務(#783);連線沒有的項目是 `nil`,畫面不顯示。
        return HostSettings(youShouldKnow: capabilities.youShouldKnow.value == nil ? nil : youShouldKnow)
    }

    /// 這台主機的 ADE 狀態 model:每台主機只建一次;沒有主機服務連線時沒有。
    package func adeStatusModel() -> ADEStatusModel? {
        if let adeStatus { return adeStatus }
        guard let connection = capabilities.hostServiceConnection.value else { return nil }
        let savedSystem: HostOperatingSystem? = if case .host(let id) = host {
            environment.roster.configuration(for: id)?.operatingSystem
        } else { nil }
        let model = ADEStatusModel(
            host: connection, savedSystem: savedSystem,
            reportUnknown: { [reporter = UnknownInterpretationReporter(), environment] kinds in
                reporter.note(kinds: kinds, to: environment.diagnosticEvents())
            })
        adeStatus = model
        return model
    }

    /// 這台主機的 herdr 代為更新(#1733):每台主機只建一次,離開畫面後回來接得上;沒有主機服務連線時沒有。
    /// 只給 HTTPS 與中繼主機用,SSH 主機由 Purrdr 更新。
    package func herdrUpdateModel() -> HerdrRemoteUpdateModel? {
        if let herdrUpdate { return herdrUpdate }
        guard let connection = capabilities.hostServiceConnection.value else { return nil }
        let model = HerdrRemoteUpdateModel(
            host: connection,
            reportUnknown: { [reporter = UnknownInterpretationReporter(), environment] kinds in
                reporter.note(kinds: kinds, to: environment.diagnosticEvents())
            })
        herdrUpdate = model
        return model
    }

    /// 這台主機的 herdr 準備 model(#1580):每台主機只建一次;沒有主機服務連線時沒有。
    package func herdrSetupModel() -> HerdrSetupModel? {
        if let herdrSetup { return herdrSetup }
        guard let connection = capabilities.hostServiceConnection.value else { return nil }
        let savedSystem: HostOperatingSystem? = if case .host(let id) = host {
            environment.roster.configuration(for: id)?.operatingSystem
        } else { nil }
        let detector = capabilities.agentDetector.value
        let model = HerdrSetupModel(
            host: connection, savedSystem: savedSystem,
            installedAgents: { try? await detector?.installedAgents() },
            reportUnknown: { [reporter = UnknownInterpretationReporter(), environment] kinds in
                reporter.note(kinds: kinds, to: environment.diagnosticEvents())
            })
        model.onReady = { [weak self] in self?.list.updates.retryNow() }
        herdrSetup = model
        return model
    }

    /// 這台主機的 Agent 整合 model(#828):每台主機只建一次;沒有主機服務連線(UI 測試的替身)時沒有。
    package func agentIntegrationModel() -> AgentIntegrationModel? {
        if let agentIntegration { return agentIntegration }
        guard let connection = capabilities.hostServiceConnection.value else { return nil }
        let model = AgentIntegrationModel(
            activation: connection,
            advertises: { [capabilities] in await capabilities.hostServiceConnection.value?.hostAdvertises(.agentActivation) },
            isReadOnly: { [state] in state.readOnly.isReadOnly },
            reportUnknown: { [reporter = UnknownInterpretationReporter(), environment] kinds in
                reporter.note(kinds: kinds, to: environment.diagnosticEvents())
            },
            onActivated: { [weak self] agent in self?.recordActivated(agent) })
        agentIntegration = model
        return model
    }

    /// 這支裝置替某個 Agent 送出啟用成功:本機的「啟用哪些 Agent」一起加上它,設定頁的開關才與主機的啟用一致
    /// (使用者決定:自己關掉的 Agent,打開它的聊天會自動重新啟用)。不是已存主機時不做事。
    package func recordActivated(_ agent: AgentID) {
        guard case .host(let id) = host, environment.roster.isSaved(id) else { return }
        let enabled = environment.roster.enabledAgents(on: host)
        guard !enabled.contains(agent) else { return }
        environment.roster.setEnabledAgents(enabled.union([agent]), for: id)
    }

    /// 主機頁「Agent」子頁的 model;不是已存主機(範例主機)時是 `nil`。
    package func agentSettings() -> HostAgentSettingsModel? {
        guard case .host(let id) = host, environment.roster.isSaved(id) else { return nil }
        let roster = environment.roster
        let selection = host
        return HostAgentSettingsModel(
            enabled: roster.enabledAgents(on: selection),
            detect: { [self] in try await detectAgents() },
            save: { roster.setEnabledAgents($0, for: id) },
            current: { roster.enabledAgents(on: selection) },
            activation: capabilities.hostServiceConnection.value,
            advertises: { [capabilities] in await capabilities.hostServiceConnection.value?.hostAdvertises(.agentActivation) },
            isReadOnly: { [state] in state.readOnly.isReadOnly },
            reportUnknown: { [reporter = UnknownInterpretationReporter(), environment] kinds in
                reporter.note(kinds: kinds, to: environment.diagnosticEvents())
            })
    }

    /// 這台主機能不能在既有 Workspace 新增聊天(列長按選單的「在此新增聊天」,也是新增聊天能不能選既有 Workspace 的條件)。
    /// HTTPS 主機要主機服務 0.15.0 起(`tab.create`);還不知道版本(還沒連上)時先提供,送出時版本不足會說明要更新主機服務。
    var supportsNewChatInWorkspace: Bool {
        guard traits.usesHostService, case .host = host else { return true }
        return state.supports(.tabCreate)
    }

    /// 方案用量的來源:一律經主機服務讀(ADR-0023;Demo 主機的主機服務是記憶體裡的假資料,#775),
    /// 主機服務沒裝、太舊或連不上就顯示錯誤,不退回舊的 SSH 腳本(#783)。還沒配對或不是真的主機服務連線(UI 測試)沒有來源。
    func planUsageSource(for agent: AgentID, account: PlanUsageAccount = .host) -> PlanUsageSource? {
        switch host {
        case .demo:
            guard let connection = capabilities.hostServiceConnection.value else { return nil }
            return .hostService(
                connection, agent: agent, hostID: HostsModel.demoID, hostName: "Demo", account: account, consent: capabilities.consent)
        case .host(let id):
            guard let configuration = environment.roster.configuration(for: id),
                AgentHostCapabilities.resolve(agent, over: .https).planUsage, state.isPaired, !configuration.needsReconfirmation,
                let connection = capabilities.hostServiceConnection.value
            else { return nil }
            return .hostService(
                connection, agent: agent, hostID: id.uuidString, hostName: configuration.name, account: account,
                consent: environment.hostConsent)
        }
    }

    /// 主機上有哪些 Agent:經主機服務唯讀偵測(`agents.installed`)。連不上時丟出錯誤,與一個都沒裝(空集合)分得出來。
    func detectAgents() async throws -> Set<AgentID> {
        guard let detector = capabilities.agentDetector.value else { throw HostAgentDetectionError.unavailable }
        return try await detector.installedAgents()
    }
}

extension TerminalFontSize {
    /// `footnote` text style 在目前 Dynamic Type 下的點數(#998,原 #918 用 subheadline):終端機沒有偏好時的預設字級(上限由 model 套用)。
    static func footnotePoints() -> Double {
        #if canImport(UIKit)
        Double(UIFont.preferredFont(forTextStyle: .footnote).pointSize)
        #else
        TerminalFontSize.default
        #endif
    }
}
