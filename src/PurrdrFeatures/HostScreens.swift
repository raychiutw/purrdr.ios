import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// 跨主機的畫面 model 工廠(#564):主機挑選、數據用量、方案用量與新增／編輯主機。
/// 作用在單一主機的畫面 model 在那台主機的成員上(`HostMember+Screens.swift`);這裡的畫面要列出所有主機,或還沒有成員(新增主機)。
/// 清單狀態從 `HostsModel` 讀,不寫。
@MainActor
public struct HostScreens {
    let hosts: HostsModel

    /// 數據用量頁的 model(#354):主機選單是 Demo 主機加上所有已存主機,預設看目前主機(#334);在這裡改主機只改這個畫面的選取,不動聊天列表的目前主機(切換規則,#390)。
    public func dataUsage() -> DataUsageModel {
        DataUsageModel(
            meter: hosts.trafficMeter ?? TrafficMeter(store: InMemoryTrafficStore()), hosts: hosts.hostOptions { _ in true },
            currentHost: hosts.agentList.currentHost)
    }

    /// 方案用量畫面的 model(#177):打開畫面時建立。主機選單是 Demo 主機加上所有已存主機，預設選取中主機。
    /// `host`、`agent` 有值時直接選那台與那個 Agent(用量區的「啟用用量顯示」導到這裡的同意流程)。
    public func planUsage(host: HostSelection? = nil, agent: AgentID? = nil) -> PlanUsageModel {
        let hosts = hosts
        return PlanUsageModel(
            hosts: hosts.hostOptions { _ in true }, fallback: hosts.selection, store: hosts.planUsageSelection,
            currentHost: host ?? hosts.agentList.currentHost, initialAgent: agent,
            enabledAgents: { [weak hosts] in hosts?.enabledAgents(on: $0) ?? Set(HostAgentSettings.configurable) }
        ) { [weak hosts] host, agent in
            hosts?.planUsageSource(host, agent)
        }
    }

    /// 所有主機用量頁的 model(#794,ADR-0023):同一個帳號在多台主機合併成一列;Demo 模式用範例讀數。
    public func crossHostUsage() -> CrossHostUsageModel {
        let hosts = hosts
        if hosts.isDemoMode {
            return CrossHostUsageModel(
                hosts: [], agents: AgentHostCapabilities.planUsageAgents, hasSource: { _, _ in false }, read: { _, _, _ in nil },
                cache: hosts.crossHostUsageCache, samples: CrossHostUsageModel.demoSamples(now: Date()))
        }
        return CrossHostUsageModel(
            hosts: hosts.hostOptions { _ in true }, agents: AgentHostCapabilities.planUsageAgents,
            hasSource: { host, agent in hosts.hasListedPlanUsageSource(host, agent) },
            read: { host, agent, manually in
                guard let source = hosts.planUsageSource(host, agent) else { return nil }
                return try await source.reader(manually: manually)()
            },
            cache: hosts.crossHostUsageCache)
    }

    /// 中繼用量(purrdr.ios#1332):有中繼連線方式的已存主機,各自經現有連線讀 `relay.status`;Demo 模式沒有。
    /// 中繼服務頁與它推入的主機用量頁共用同一個,點進去不必重讀。
    public func relayUsage() -> RelayUsageModel { hosts.relayUsage }

    /// 登入 Shell、檔案的主機挑選鈕(#245):只列支援的主機,預設上次選的電腦或選取中主機。
    /// 檔案只有 SSH 主機;登入 Shell 還包括主機服務有 `login_shell` 的 HTTPS 主機。
    public func hostPicker(for scope: HostPickerScope, preferring: HostSelection? = nil) -> HostPickerModel {
        let hosts = hosts
        let options = hosts.hostOptions { scope == .loginShell ? hosts.offersLoginShell($0) : $0.supportsLoginShell }
        return .remembering(scope, options: options, fallback: hosts.selection, store: hosts.hostPickerStore, preferring: preferring)
    }

    /// 檔案與主機 tab 頂列的主機選單(#390):只改選取中主機、不列「所有主機」,在那裡換主機不動聊天列表的篩選。
    /// 範例主機啟用前不列入。
    public func selectedHostPicker() -> HostPickerModel {
        HostPickerModel(options: hosts.hostOptions { _ in true }, preferred: [hosts.selection]) { [weak hosts] in
            hosts?.select($0)
        }
    }

    /// 新增聊天的主機挑選鈕(#245):所有主機;預設聊天列表目前篩選的主機(#244),所有主機時用選取中主機。
    public func newChatHost(preferring host: HostSelection? = nil) -> HostSelection {
        let listed = hosts.newItemHostOptions.map(\.id)
        return [host ?? hosts.agentList.currentHost, hosts.selection].compactMap { $0 }.first(where: listed.contains) ?? listed.first ?? .demo
    }

    /// 新增主機(`editing` 為 `nil`)或編輯既有主機的畫面 model。`method`:新增時預選的連線方式。
    public func makeEditor(
        editing: HostConfiguration? = nil, method: HostConfiguration.ConnectionMethod? = nil, connectionTarget: HostConnectionTarget? = nil,
        sleep: Sleep? = nil
    ) -> HostEditorModel {
        let hosts = hosts
        let editor = HostEditorModel(
            store: hosts.store, editing: editing, dependencies: hosts.connectionDependencies,
            icon: editing.map { hosts.icon(for: $0.id) } ?? .default, saveIcon: { [weak hosts] in hosts?.setIcon($0, for: $1) },
            renameHost: { [weak hosts] id, name in try hosts?.rename(id, to: name) }, connectionTarget: connectionTarget, sleep: sleep)
        if let method, editing == nil || editor.isAddingConnection { editor.connectionMethod = method }
        editor.attachTraffic(hosts.trafficProvider)
        editor.setReportUnknown(unknownReporter())
        if let id = editing?.id { editor.setOnHerdrUpdated { [weak hosts] in Task { await hosts?.rereadSnapshot(of: id) } } }
        return editor
    }

    /// 連線測試階段的 herdr 更新看不懂回應時記診斷。
    private func unknownReporter() -> @MainActor (Set<InterpretationKind>) -> Void {
        let reporter = UnknownInterpretationReporter()
        return { [weak hosts] kinds in
            guard let hosts else { return }
            reporter.note(kinds: kinds, to: hosts.diagnosticEvents)
        }
    }

    /// 所有新增入口(歡迎頁、主機清單「＋」、「⋯」選單)開的新增主機引導(#341)。
    public func makeAddHostGuide() -> AddHostGuideModel {
        let guide = AddHostGuideModel(
            store: hosts.store, dependencies: hosts.connectionDependencies, isSignedIn: hosts.guideSignedInCheck)
        guide.attachTraffic(hosts.trafficProvider)
        guide.setReportUnknown(unknownReporter())
        guide.attachHostServiceInstaller { [hosts] in hosts.hostServiceInstaller(for: $0) }
        guide.attachAgentIntegration { [hosts] in hosts.agentIntegrationOffer(for: $0) }
        guide.attachHerdrSetup { [hosts] in hosts.member(for: .host($0.id)).herdrSetupModel() }
        guide.attachADEStatus { [hosts] in hosts.member(for: .host($0.id)).adeStatusModel() }
        guide.attachRelaySetup(makeRelaySetup())
        return guide
    }

    /// 純中繼配對(#1045)的畫面 model;沒有中繼執行設定(UI 測試以外的舊組合)時 `nil`,不顯示入口。
    /// 核准後把裝置權杖、app 金鑰與中繼主機存下,再交給 `hosts.didSave` 以一般流程連線(由畫面的 `onSaved` 呼叫)。
    /// `saveHost` 預設存成一台新的中繼主機;既有主機改用中繼退回掃 QR 時改成併進原主機(`makeRelayConnectionSetup`)。
    public func makeRelayPairing() -> RelayPairingModel? {
        makeRelayPairing(saveHost: nil)
    }

    func makeRelayPairing(saveHost customSave: RelayPairingModel.SaveHost?) -> RelayPairingModel? {
        let hosts = hosts
        let pair: RelayPairingModel.Pair
        if let override = hosts.relayPairingOverride {
            pair = override
        } else if hosts.hostService.usesRelayFakes {
            // UI 測試(#1098):配對碼決定結果,不連網路。
            pair = { invitation, deviceName, onHostPublicKey in
                RelayUITestingFakes.pair(invitation, deviceName: deviceName, onHostPublicKey: onHostPublicKey)
            }
        } else if let client = hosts.hostService.relayPairingClient {
            pair = { invitation, deviceName, onHostPublicKey in
                client.pair(invitation: invitation, deviceName: deviceName, onHostPublicKey: onHostPublicKey)
            }
        } else {
            return nil
        }
        let newHostSave: RelayPairingModel.SaveHost = { host, token, appKey, _ in
            let access = hosts.hostService
            try access.tokens.setDeviceToken(token, for: host)
            do {
                try access.relayAppKeys.setAppKey(appKey, for: host.id)
                try hosts.store.save(host)
            } catch {
                // 主機沒存成:不要留下沒有主機的權杖與金鑰。
                try? access.tokens.setDeviceToken(nil, for: host)
                try? access.relayAppKeys.setAppKey(nil, for: host.id)
                throw error
            }
        }
        let model = RelayPairingModel(deviceName: hosts.hostService.deviceName, pair: pair, saveHost: customSave ?? newHostSave)
        discardUnwantedToken(of: model, host: UUID(), connection: ConnectionID(UUID()))
        return model
    }

    /// 剛拿到、不會存下的權杖(不是同一台主機、存檔失敗)經這次的中繼位址與 app 金鑰撤銷後丟棄(#1383)。
    private func discardUnwantedToken(of model: RelayPairingModel, host: UUID, connection: ConnectionID) {
        model.unwantedTokenDiscarder = { [weak hosts] address, token, appKey in
            hosts?.discardUnwantedRelayToken(host: host, connection: connection, address: address, token: token, appKey: appKey)
        }
    }

    /// 第一台主機的中繼引導(#1330):選中繼服務、設定碼、掃 QR、終端機核准。沒有配對入口或中繼服務清單(Demo、測試)時 `nil`。
    public func makeRelaySetup() -> RelaySetupModel? {
        makeRelaySetup(saveHost: nil)
    }

    func makeRelaySetup(saveHost: RelayPairingModel.SaveHost?) -> RelaySetupModel? {
        guard let binding = hosts.relayServices, let pairing = makeRelayPairing(saveHost: saveHost) else { return nil }
        return RelaySetupModel(binding: binding, pairing: pairing)
    }

    /// 既有主機新增、換服務或重新配對一組中繼連線(#1331、#1375):和第一台主機的引導同一套(選中繼服務、設定碼、主機執行 `purrdr relay set`、
    /// 掃配對 QR、核准),結果併進這台主機。**不經 HTTPS／SSH、不呼叫 `relay.access`、不複製其他連線的裝置權杖**。
    /// `replacing`:更新那一組既有的中繼連線(沿用 `ConnectionID`);`nil` 是新增。兩者都不改目前使用的連線。沒有配對入口或中繼服務清單時 `nil`。
    func makeRelayConnectionSetup(for host: HostConfiguration, replacing: ConnectionID? = nil) -> RelaySetupModel? {
        let hosts = hosts
        let hostID = host.id
        guard RelayConnectionOffer.canReplace(host) == (replacing != nil) else { return nil }
        let saveIntoThisHost: RelayPairingModel.SaveHost = { paired, token, appKey, expected in
            guard case .relay(let address) = paired.connection else { throw RelayHostSupportError.hostLacksRelay }
            let current = hosts.hosts.first { $0.id == hostID } ?? host
            try hosts.applyRelayPairing(
                to: current, address: address, deviceToken: token, appKey: appKey, selecting: false, expectedIdentity: expected)
        }
        let setup = makeRelaySetup(saveHost: saveIntoThisHost)
        setup?.hostName = host.name
        if let system = host.operatingSystem { setup?.system = system }
        // 完成畫面與回呼拿到的是這台既有主機(不是配對時暫時產生的那筆)。
        setup?.pairing.savedHostResolver = { [weak hosts] _ in hosts?.hosts.first { $0.id == hostID } ?? host }
        setup?.pairing.updatesExistingConnection = replacing != nil
        // 重新配對與換服務:只能是同一台主機,公鑰要等於這組原本釘住的(只比這組自己的,不比其他連線方式)。
        if let replacing, let pinned = host.connections.first(where: { $0.id == replacing })?.connection.relay?.hostPublicKey {
            setup?.pairing.requireHostPublicKey(pinned, allowingIdentityChange: true)
        }
        if let setup { discardUnwantedToken(of: setup.pairing, host: hostID, connection: replacing ?? ConnectionID(UUID())) }
        return setup
    }

    func relayConnectionAddition(for host: HostConfiguration, mode: ConnectionAdditionMode) -> RelayConnectionAddition? {
        if let replaced = mode.replacedConnection,
            host.connections.first(where: { $0.id == replaced })?.connection.method != .relay
        {
            return nil
        }
        guard let setup = makeRelayConnectionSetup(for: host, replacing: mode.replacedConnection) else { return nil }
        if case .pairingAgain = mode { setup.scanExistingHost() }
        return RelayConnectionAddition(setup: setup)
    }

    func formConnectionAddition(_ method: HostConfiguration.ConnectionMethod, for host: HostConfiguration) -> FormConnectionAddition {
        let hosts = hosts
        let form = makeEditor(editing: host, method: method, connectionTarget: .add(ConnectionID(UUID())), sleep: hosts.sleep)
        return FormConnectionAddition(form: form) { [weak hosts] saved in hosts?.didSave(saved, selectingHost: false) }
    }

    public func connectionAdditionMethods(for host: HostConfiguration) -> [HostConfiguration.ConnectionMethod] {
        RelayModeAvailability.selectableMethods(
            relayAvailable: RelayConnectionOffer.canOfferWhenAdding(host, hasRelayServices: hosts.relayServices != nil))
    }

    /// 匯入連結(配對 QR code)開的引導,資料已齊時直接到測試連線(#344);引導接不了(原生 SSH、壞連結)時丟錯。
    public func makeImportGuide(_ url: URL) throws -> AddHostGuideModel {
        let guide = try AddHostGuideModel(
            store: hosts.store, dependencies: hosts.connectionDependencies, isSignedIn: hosts.guideSignedInCheck, shortcut: .importLink(url))
        guide.attachTraffic(hosts.trafficProvider)
        guide.attachHostServiceInstaller { [hosts] in hosts.hostServiceInstaller(for: $0) }
        guide.attachAgentIntegration { [hosts] in hosts.agentIntegrationOffer(for: $0) }
        guide.attachHerdrSetup { [hosts] in hosts.member(for: .host($0.id)).herdrSetupModel() }
        guide.attachADEStatus { [hosts] in hosts.member(for: .host($0.id)).adeStatusModel() }
        guide.attachRelaySetup(makeRelaySetup())
        return guide
    }

    /// 帶中繼欄位的配對 QR code(`purrdr://pair?…&relay_key_hash=…`)怎麼走(#1045):
    /// 直接中繼配對(不經 HTTPS 測試頁、不消耗配對碼,不需要登入或權杖);沒有中繼欄位維持 HTTPS 配對。
    public func relayImportDecision(for url: URL) -> RelayImportDecision {
        RelayImportDecision.decide(link: url)
    }

    /// 同步來、這支裝置還沒配對的 HTTPS 主機:直接到配對步驟(#344)。
    public func makePairingGuide(for host: HostConfiguration) throws -> AddHostGuideModel {
        let guide = try AddHostGuideModel(
            store: hosts.store, dependencies: hosts.connectionDependencies, isSignedIn: hosts.guideSignedInCheck, shortcut: .needsPairing(host))
        guide.attachTraffic(hosts.trafficProvider)
        return guide
    }

    /// 從主機配對指令的 QR code(`purrdr://pair?…`)新增主機：帶入欄位的編輯器。
    /// 連結不合法時丟 `HostServicePairingLinkError`。
    public func makeImportEditor(_ url: URL) throws -> HostEditorModel {
        let saveIcon: @MainActor (HostIcon, UUID) -> Void = { [weak hosts] in hosts?.setIcon($0, for: $1) }
        if HostServicePairingLink.isPairingLink(url) {
            return HostEditorModel(
                store: hosts.store, pairing: try HostServicePairingLink(url: url), dependencies: hosts.connectionDependencies, saveIcon: saveIcon)
        }
        throw HostServicePairingLinkError.notAPairingLink
    }
}
