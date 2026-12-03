import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// 一台主機的畫面 model 工廠(#564):畫面 model 作用在哪台主機,就向那台主機的成員要。
/// 清單或全 app 共用的狀態經 `environment` 取得。
extension HostMember {
    /// 這台主機的對話快取(key 加上主機身分)。
    var conversationCache: any ConversationCache {
        HostScopedConversationCache(base: environment.conversationCache, scope: host.storedValue)
    }

    /// 這台主機的對話副本同步器(#761):經主機服務讀事件日誌、斷線回來只補差異。連線方式沒有主機服務或主機沒回報主機 ID 時是 `nil`。
    package func conversationReplicaSync() async -> ConversationReplicaSync? {
        guard let service = capabilities.hostServiceConnection.value else { return nil }
        return try? await service.replicaSync(store: environment.replicaStore, scope: host.storedValue)
    }

    /// 這個 Pane 的終端機 model(標題)。
    package func terminal(paneID: String, title: String) -> PaneTerminalModel {
        PaneTerminalModel(client: terminals, paneID: paneID, title: title)
    }

    /// 這台主機的登入 Shell(標題是主機名稱;Demo 主機是回顯的 shell)。
    package func loginShell() -> LoginShellModel {
        LoginShellModel(channel: channel, title: environment.roster.name(of: host))
    }

    /// 這台主機的檔案瀏覽(從家目錄開始);壓得小的檔案以 gzip 傳輸，主機沒有 `gzip` 時記在這個成員上。
    package func folderBrowser() -> FolderBrowserModel {
        let folders = HostFolders(channel: channel, deflate: SystemDeflate(), gzipAvailability: gzipAvailability)
        return FolderBrowserModel(folders: folders, hostName: environment.roster.name(of: host), skeletonRowCounts: environment.skeletonRowCounts)
    }

    /// 把文字放進這台主機某個聊天的輸入框(草稿):新增聊天沒送出的第一則訊息(#272)。
    package func keepDraft(_ text: String, paneID: String) {
        drafts.save(text, chatKey: paneID, session: nil)
    }

    /// 這台主機上某個 Agent 的對話 model(列表看到的 session)。非選取中主機的聊天在標題列帶主機名(#44)。
    package func conversation(_ route: ChatRoute, sessionID: String?) -> ConversationModel {
        let environment = environment
        let host = host
        // 聊天跟著主機事件日誌即時更新(#762);沒有主機服務的連線方式沒有。
        var journalSync: (@Sendable () async -> ConversationReplicaSync?)?
        if capabilities.hostServiceConnection.value != nil {
            journalSync = { [self] in await conversationReplicaSync() }
        }
        // 離線時讀手機上的對話副本(#781)。
        let replicaStore = environment.replicaStore
        let paneID = route.paneID
        let offlineConversation: @Sendable () -> OfflineConversation? = {
            OfflineConversation.read(store: replicaStore, scope: host.storedValue, chatKey: paneID, limit: CachedConversation.maxMessages)
        }
        let model = ConversationModel(
            client: client, transcripts: transcripts, paneID: route.paneID, knownSessionID: sessionID,
            // 列表已有這個 pane 的對話目標:找對話檔與讀主機狀態並行(#661)。
            knownTarget: sessionID == nil ? nil : list.updates.snapshot?.agents.first { $0.paneID == route.paneID }?.transcriptTarget,
            cache: conversationCache, drafts: drafts,
            slashDiscovery: capabilities.slashDiscovery.value,
            haptics: environment.haptics(),
            // 標題列副標一律是聊天所在主機的名稱(#270)。
            hostName: { environment.roster.name(of: host) },
            images: ComposerAttachments.Dependencies(
                uploader: uploader, store: environment.attachmentStore, videoCompressor: AVVideoCompressor(),
                isOnCellular: { [meter = environment.trafficMeter()] in meter?.currentNetwork == .cellular }),
            updates: list.updates,
            // 送出管線(#299):機密偵測在最前面(#302,只在本機判斷),再來是撤回倒數(#300),
            // 倒數結束時離線就排進這台主機的離線佇列(#301)。
            // 「做完再送」開著時排進主機的佇列(#305),不經撤回倒數與離線佇列。
            sendStages: SendStages(
                secretCheck: SecretCheck(),
                sendWhenDone: SendWhenDoneStep(model: SendWhenDoneModel(host: sendWhenDoneHost, paneID: route.paneID)),
                undo: UndoSendCountdown(seconds: { environment.undoSendSeconds() }),
                offlineQueue: OfflineQueueStep(queue: environment.offlineQueues.queue(for: host))),
            // 註記屬於聊天所在的主機(#23)、圖片縮圖讀這台(#225)、變更頁讀這台的 git(#310)、
            // context 取自這台 status line 檔(#388;Antigravity 的包裝只有 SSH 主機,#448)、
            // 對話紀錄認不得的行記到診斷紀錄(#449)、離開期間摘要用上次離開的時間(#308)。
            links: ConversationModel.HostLinks(
                youShouldKnow: offersMachineSettings ? youShouldKnow : nil, agentFiles: agentFiles, gitChanges: gitChanges,
                sessionStatusReader: sessionStatus,
                agentSessionStatusReaders: antigravityStatus.map { [.agy: $0] } ?? [:],
                onTranscriptSkips: TranscriptSkipLog.shared.report,
                onPromptDelivered: { environment.reviewPrompt()?.promptDelivered() },
                awayStart: { environment.agentList.awayStart(for: route) },
                operationTimings: environment.operationTimings(),
                // 點進聊天的讀取量依這支裝置目前的網路類型(#656);每次讀取當下才問。
                readLimits: { TranscriptReadLimits.limits(for: environment.trafficMeter()?.currentNetwork) },
                // 讀對話失敗的原因與作答結果記進診斷(#713;橫幅本身不說原因)。
                diagnosticEvents: environment.diagnosticEvents(),
                journalSync: journalSync, offlineConversation: offlineConversation),
            // 模型目錄(#385):主機快取 → 公開目錄 → 內建對照表。
            modelCatalog: ModelCatalogResolver(host: SSHModelCatalogReader(channel: channel), publicCatalog: environment.publicModelCatalog),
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
            supportsExistingWorkspaces: supportsNewChatInWorkspace)
        if let workspaceID { model.preselectWorkspace(workspaceID) }
        return model
    }

    /// 用量區(#389):面板(單一 Agent)與主機 tab(Claude 與 Codex)共用。HTTPS 主機沒有來源,整區是「等主機服務支援」。
    /// `detectsInstallation`:主機 tab 只列主機上偵測到的 Agent(Antigravity,#465);面板的 Agent 是聊天正在跑的,不偵測。
    package func usageSection(agents: [AgentID], detectsInstallation: Bool = false) -> UsageSectionModel {
        // 只查、只列這台主機啟用的 Agent(#477)。
        let enabled = environment.roster.enabledAgents(on: host)
        let shown = agents.filter { HostAgentSettings.showsUsage(of: $0, enabled: enabled) }
        return UsageSectionModel(
            hostName: environment.roster.name(of: host), agents: shown, display: environment.usageDisplay, detectsInstallation: detectsInstallation
        ) { [self] agent in
            planUsageSource(for: agent)
        }
    }

    /// 這台主機的主機設定(#274):主機頁(主機清單的 ⓘ)下方的主機主題、You should know、Codex 啟動器。
    /// 不是已存主機時是 `nil`;這台主機沒有的項目(HTTPS 沒有通道,#730)在 `HostSettings` 裡是 `nil`,畫面不顯示。
    package func settings() -> HostSettings? {
        guard case .host(let id) = host, environment.roster.isSaved(id) else { return nil }
        // 主機主題與 Codex 啟動器走主機服務,HTTPS 主機也有(#757、#796);You should know 要主機通道。
        let launcher = codexLauncherModel()
        guard offersMachineSettings else {
            return HostSettings(
                hostTheme: capabilities.hostTheme.value == nil ? nil : hostTheme, youShouldKnow: nil, codexLauncher: launcher)
        }
        return HostSettings(hostTheme: hostTheme, youShouldKnow: youShouldKnow, codexLauncher: launcher)
    }

    /// Codex 啟動器的 model:每台主機只建一次(畫面每次重繪都會呼叫,已有就不再寫回,否則改了被觀察的狀態會無限重繪)。
    /// 沒有主機服務連線(UI 測試的替身)時沒有。
    private func codexLauncherModel() -> CodexLauncherModel? {
        if let codexLauncher { return codexLauncher }
        guard let connection = capabilities.hostServiceConnection.value else { return nil }
        let launcher = CodexLauncherModel(host: HostServiceCodexLauncher(connection: connection))
        codexLauncher = launcher
        return launcher
    }

    /// 主機頁「Agent」子頁的 model;不是已存主機(範例主機)時是 `nil`。
    package func agentSettings() -> HostAgentSettingsModel? {
        guard case .host(let id) = host, environment.roster.isSaved(id) else { return nil }
        let roster = environment.roster
        return HostAgentSettingsModel(
            enabled: roster.enabledAgents(on: host),
            detect: { [self] in try await detectAgents() },
            save: { roster.setEnabledAgents($0, for: id) })
    }

    /// 這台主機能不能在既有 Workspace 新增聊天(Workspace 標題選單的「在此新增聊天」,也是新增聊天能不能選既有 Workspace 的條件)。
    /// HTTPS 主機要主機服務 0.15.0 起(`tab.create`);還不知道版本(還沒連上)時先提供,送出時版本不足會說明要更新主機服務。
    var supportsNewChatInWorkspace: Bool {
        guard traits.usesHostService, case .host = host else { return true }
        return state.supports(.tabCreate)
    }

    /// 方案用量的來源:Demo 主機是本機假資料(不耗 token 與傳輸);真的主機一律經主機服務讀(ADR-0023),
    /// 主機服務沒裝、太舊或連不上就顯示錯誤,不退回舊的 SSH 腳本。還沒配對或不是真的主機服務連線(UI 測試)沒有來源。
    func planUsageSource(for agent: AgentID) -> PlanUsageSource? {
        switch host {
        case .demo:
            // Demo 一樣經主機服務協定讀用量(#775);沒有傳輸的組合才讀 Demo 通道。
            if let connection = capabilities.hostServiceConnection.value {
                return .hostService(
                    connection, agent: agent, hostID: HostsModel.demoID, hostName: "Demo", consent: capabilities.consent)
            }
            return environment.agentHostServices.planUsage(
                for: agent,
                ssh: AgentHostServices.SSHContext(
                    channel: channel, files: nil, cost: .free, hostID: HostsModel.demoID, consent: capabilities.consent))
        case .host(let id):
            guard let configuration = environment.roster.configuration(for: id),
                AgentHostCapabilities.resolve(agent, over: .https).planUsage, state.isPaired, !configuration.needsReconfirmation,
                let connection = capabilities.hostServiceConnection.value
            else { return nil }
            return .hostService(
                connection, agent: agent, hostID: id.uuidString, hostName: configuration.name, consent: environment.hostConsent)
        }
    }

    /// 主機上有哪些 Agent:SSH 看設定資料夾(唯讀);HTTPS 看 herdr 快照裡出現過的種類。連不上時丟出錯誤。
    func detectAgents() async throws -> Set<AgentID> {
        if case .snapshot = traits.agentDetection {
            // 不為了偵測另外讀快照(會搶走列表自己的讀取):列表讀到之後才有,還沒有就稍後再試。
            guard let snapshot = list.snapshot else { throw HostAgentDetectionError.unavailable }
            return Set(snapshot.agents.map { AgentID(herdrName: $0.kind) })
        }
        return try await HostAgentDetector(files: HostFiles(channel: channel)).installedAgents()
    }
}
