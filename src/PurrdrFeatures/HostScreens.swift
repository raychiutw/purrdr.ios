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
    public func newChatHostPicker(preferring host: HostSelection? = nil) -> HostPickerModel {
        .newChat(options: hosts.hostOptions { _ in true }, currentHost: host ?? hosts.agentList.currentHost, selection: hosts.selection)
    }

    /// 新增主機(`editing` 為 `nil`)或編輯既有主機的畫面 model。`method`:新增時預選的連線方式。
    public func makeEditor(
        editing: HostConfiguration? = nil, method: HostConfiguration.ConnectionMethod? = nil, connectionTarget: HostConnectionTarget? = nil
    ) -> HostEditorModel {
        let hosts = hosts
        let editor = HostEditorModel(
            store: hosts.store, editing: editing, credentials: hosts.credentials, hostService: hosts.hostService,
            icon: editing.map { hosts.icon(for: $0.id) } ?? .default, saveIcon: { [weak hosts] in hosts?.setIcon($0, for: $1) },
            renameHost: { [weak hosts] id, name in try hosts?.rename(id, to: name) }, connectionTarget: connectionTarget,
            makeChannel: hosts.makeChannel)
        if editing == nil, let method { editor.connectionMethod = method }
        // 已存主機可改用中繼模式(#1045:有啟用動作);新增主機走引導的「用中繼配對」。
        editor.relayAvailable = hosts.relayAvailability()
        // 連線方式頁的 sheet(#1269):中繼的啟用是取代「目前使用」那組,所以只有編輯目前使用那組時才有(新增與編輯其他組沒有,P15 起再開放新增)。
        let targetsCurrent: Bool
        switch connectionTarget {
        case nil: targetsCurrent = true
        case .edit(let id)?: targetsCurrent = id == editing?.currentConnectionID
        case .add?: targetsCurrent = false
        }
        editor.relayActivation = targetsCurrent ? editing.flatMap { makeRelayActivation(for: $0) } : nil
        editor.attachTraffic(hosts.trafficProvider)
        editor.attachTokenRetirement { [weak hosts] single, secret, token in
            hosts?.retireReplacedToken(of: single, secret: secret, token: token)
        }
        return editor
    }

    /// 所有新增入口(歡迎頁、主機清單「＋」、「⋯」選單)開的新增主機引導(#341)。
    public func makeAddHostGuide() -> AddHostGuideModel {
        let guide = AddHostGuideModel(
            store: hosts.store, credentials: hosts.credentials, hostService: hosts.hostService, isSignedIn: hosts.guideSignedInCheck,
            makeChannel: hosts.makeChannel)
        guide.attachTraffic(hosts.trafficProvider)
        guide.attachHostServiceInstaller { [hosts] in hosts.hostServiceInstaller(for: $0) }
        guide.attachAgentIntegration { [hosts] in hosts.agentIntegrationOffer(for: $0) }
        guide.attachRelayPairing(makeRelayPairing())
        return guide
    }

    /// 已存主機改用中繼模式的啟用流程(#1045);沒有中繼執行設定(沒登入後台的組合、UI 測試)時 `nil`。
    /// 已用 HTTPS 配對過(有裝置權杖)的主機經那條連線請主機服務登錄;SSH 主機與沒配對過的沒有裝置權杖,引導改走「用中繼配對」。
    public func makeRelayActivation(for host: HostConfiguration) -> RelayActivationModel? {
        if hosts.hostService.usesRelayFakes { return makeFakeRelayActivation(for: host) }
        guard let runtime = hosts.hostService.relayRuntime else { return nil }
        let hosts = hosts
        var connection: HTTPSHostConnection?
        if let address = host.hostService, (try? hosts.hostService.tokens.deviceToken(for: host)) != nil {
            connection = hosts.hostService.connection(for: host, address: address) as? HTTPSHostConnection
        }
        let paired = connection
        // 啟用流程的診斷(#1211):以主機 id 換匿名序號。
        let diagnostics = runtime.diagnostics.map { RelayConnectionLog.context($0, host: host.id.uuidString) }
        return RelayActivationModel(
            host: host, availability: paired == nil ? .needsRelayPairing : .canActivate,
            isAvailable: { hosts.relayAvailability() },
            isReadOnly: { (try? await paired?.isReadOnlyDevice()) ?? false },
            enroll: { name in
                guard let paired else { throw HostServiceError.notPaired }
                return try await runtime.enroll(on: paired, name: name, diagnostics: diagnostics)
            },
            verify: { address in
                // 沿用連線測試同款的輕量讀取:經中繼讀一次 Agent 列表,用完就斷線。
                let connection = hosts.hostService.connection(for: host, relay: address)
                diagnostics?.emit(RelayDiagnosticEvent("verify_connection_opened"))
                do {
                    _ = try await HerdrClient(connection: connection).snapshot()
                    await connection.disconnect()
                    diagnostics?.emit(RelayDiagnosticEvent("verify_connection_closed", reason: "ok"))
                } catch {
                    await connection.disconnect()
                    diagnostics?.emit(RelayDiagnosticEvent("verify_connection_closed", reason: RelayDiagnosticsContext.reason(of: error)))
                    throw error
                }
            },
            save: { updated in try hosts.store.save(updated) },
            discard: { address in await runtime.discard(address, diagnostics: diagnostics) },
            diagnostics: diagnostics)
    }

    /// UI 測試的假中繼(#1098):有裝置權杖的 HTTPS 主機可以啟用,啟用不碰主機與後台,存下來的主機連線方式換成中繼。
    private func makeFakeRelayActivation(for host: HostConfiguration) -> RelayActivationModel {
        let hosts = hosts
        let hasToken = host.hostService != nil && (try? hosts.hostService.tokens.deviceToken(for: host)) != nil
        return RelayActivationModel(
            host: host, availability: hasToken ? .canActivate : .needsRelayPairing,
            isAvailable: { hosts.relayAvailability() },
            isReadOnly: { false },
            enroll: { name in try await RelayUITestingFakes.enroll(name: name) },
            verify: { _ in },
            save: { updated in try hosts.store.save(updated) },
            discard: { _ in })
    }

    /// 純中繼配對(#1045)的畫面 model;沒有中繼執行設定(沒登入後台的組合、UI 測試)時 `nil`,不顯示入口。
    /// 核准後把裝置權杖與中繼主機存下,再交給 `hosts.didSave` 以一般流程連線(由畫面的 `onSaved` 呼叫)。
    public func makeRelayPairing() -> RelayPairingModel? {
        let hosts = hosts
        let pair: RelayPairingModel.Pair
        if hosts.hostService.usesRelayFakes {
            // UI 測試(#1098):配對碼決定結果,不連網路。
            pair = { invitation, deviceName, onHostPublicKey in
                RelayUITestingFakes.pair(invitation, deviceName: deviceName, onHostPublicKey: onHostPublicKey)
            }
        } else if let client = hosts.hostService.relayPairingClient {
            pair = { invitation, deviceName, onHostPublicKey in
                client.pair(
                    invitation: invitation, deviceName: deviceName, member: hosts.relayMember(), onHostPublicKey: onHostPublicKey)
            }
        } else {
            return nil
        }
        return RelayPairingModel(
            isAvailable: { hosts.relayAvailability() }, deviceName: hosts.hostService.deviceName, pair: pair,
            saveHost: { host, token in
                let tokens = hosts.hostService.tokens
                try tokens.setDeviceToken(token, for: host)
                do {
                    try hosts.store.save(host)
                } catch {
                    // 主機沒存成:不要留下沒有主機的權杖。
                    try? tokens.setDeviceToken(nil, for: host)
                    throw error
                }
            })
    }

    /// 匯入連結(主機分享連結、配對 QR code)開的引導,資料已齊時直接到測試連線(#344);引導接不了(原生 SSH、壞連結)時丟錯。
    public func makeImportGuide(_ url: URL) throws -> AddHostGuideModel {
        let guide = try AddHostGuideModel(
            store: hosts.store, credentials: hosts.credentials, hostService: hosts.hostService, isSignedIn: hosts.guideSignedInCheck,
            makeChannel: hosts.makeChannel, shortcut: .importLink(url))
        guide.attachTraffic(hosts.trafficProvider)
        guide.attachHostServiceInstaller { [hosts] in hosts.hostServiceInstaller(for: $0) }
        guide.attachAgentIntegration { [hosts] in hosts.agentIntegrationOffer(for: $0) }
        guide.attachRelayPairing(makeRelayPairing())
        return guide
    }

    /// 帶中繼欄位的配對 QR code(`purrdr://pair?…&relay_key_hash=…`)怎麼走(#1045):
    /// 入口可用就直接中繼配對(不經 HTTPS 測試頁、不消耗配對碼);不可用就說明原因與下一步;沒有中繼欄位維持 HTTPS 配對。
    public func relayImportDecision(for url: URL) -> RelayImportDecision {
        RelayImportDecision.decide(link: url, isSignedIn: hosts.relayMember() != nil, relayAvailable: hosts.relayAvailability())
    }

    /// 同步來、這支裝置還沒配對的 HTTPS 主機:直接到配對步驟(#344)。
    public func makePairingGuide(for host: HostConfiguration) throws -> AddHostGuideModel {
        let guide = try AddHostGuideModel(
            store: hosts.store, credentials: hosts.credentials, hostService: hosts.hostService, isSignedIn: hosts.guideSignedInCheck,
            makeChannel: hosts.makeChannel, shortcut: .needsPairing(host))
        guide.attachTraffic(hosts.trafficProvider)
        return guide
    }

    /// 從主機分享連結或主機配對指令的 QR code(`purrdr://pair?…`)新增主機：帶入欄位的編輯器。
    /// 連結不合法時丟 `HostShareLinkError` 或 `HostServicePairingLinkError`。
    public func makeImportEditor(_ url: URL) throws -> HostEditorModel {
        let saveIcon: @MainActor (HostIcon, UUID) -> Void = { [weak hosts] in hosts?.setIcon($0, for: $1) }
        if HostServicePairingLink.isPairingLink(url) {
            return HostEditorModel(
                store: hosts.store, pairing: try HostServicePairingLink(url: url), credentials: hosts.credentials,
                hostService: hosts.hostService, saveIcon: saveIcon, makeChannel: hosts.makeChannel)
        }
        return HostEditorModel(
            store: hosts.store, importing: try HostShareLink.decode(url), credentials: hosts.credentials, hostService: hosts.hostService,
            saveIcon: saveIcon, makeChannel: hosts.makeChannel)
    }
}
