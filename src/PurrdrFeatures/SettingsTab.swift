import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import PurrdrHTTPS
import SwiftUI

private struct StatusRunKey: Equatable {
    let active: Bool
    let selected: Bool
    /// 與聊天同一個 key(`MergedAgentListModel.runKey`):連線方式改變、進出 Demo 模式換掉 list 時才會重來。
    let lists: [ObjectIdentifier]
}

/// 設定 tab(#851、#852、#853、#1266、ADR-0025):根頁依序是帳號卡、主機清單(每台一列,含狀態)、「用量」、一般設定(外觀與 App 鎖就地控制,即時動態、Demo 模式推頁;通知只在主機頁)與支援、關於。
///
/// 頂列只有大標題「設定」與右上「＋」(新增主機),沒有電腦圖示選單與頭像。點帳號卡推入帳號頁、點主機推入它的詳細頁(第 2 層,標題是主機名稱);
/// 在設定瀏覽主機不改選取中主機與目前主機。新增主機引導、帳號頁與子頁在同一個 `NavigationStack` 內 push,不疊 sheet。
struct SettingsTab: View {
    let hosts: HostsModel
    let member: MemberModel
    /// Purrdr Plus 關閉的版本是 `nil`(沒有 Plus 頁與主機同步)。
    let plus: SubscriptionModel?
    /// 主機同步在帳號頁(#853);Plus 關閉的版本是 `nil`。
    let hostSync: HostSyncModel?
    /// 等著匯入的主機配對連結(深層連結帶進來的);開啟後清掉。
    @Binding var importURL: URL?
    /// 等著開編輯頁的主機(點了主機服務通知);開啟後清掉。
    @Binding var hostServiceID: UUID?
    /// 要直接開新增主機引導(Agent 列表空狀態的「新增主機」);開啟後清掉。
    @Binding var addHost: Bool
    /// 要直接開所有主機用量頁(點了方案用量通知或聊天面板的入口);開啟後清掉。
    @Binding var openAllUsage: Bool
    /// 要直接開某台主機的 Agent 頁(聊天用量面板的「開啟用量讀取」,#1267);開啟後清掉。
    @Binding var openAgentsHostID: UUID?
    /// 要直接開某台主機的 herdr 頁(聊天列表的「完成設定」,#1580);開啟後清掉。
    @Binding var openHerdrHostID: UUID?
    @Binding var openADEPage: TopNavigationModel.ADEPageRequest?
    @Binding var openConnectionsHostID: UUID?
    /// 要直接開某台主機的詳細頁(`purrdr://settings/host/<id>`);開啟後清掉。
    @Binding var openHostID: UUID?
    /// 要直接開帳號頁(點了每日上限通知);開啟後清掉。
    @Binding var openAccountPage: Bool
    /// 要直接開 Purrdr Plus 頁(`purrdr://plus`,ADR-0030);開啟後清掉。
    @Binding var openPlusPage: Bool
    /// 一般設定各頁、支援與關於用的 App 設定內容(#853)。
    let settings: GeneralSettings
    /// 設定 tab 是不是目前選中的 tab;離開 tab(例如推播導向聊天)時收起全螢幕與 sheet,避免它們蓋在別的 tab 上。
    var isSelected = true
    let interruptions: InterruptionCenter

    @Environment(\.scenePhase) private var scenePhase
    @State private var flow = SettingsFlow()
    /// 只給帳號頁的通知對話框用(登入／加入流程在 sheet 自己的狀態裡,#1263)。
    @State private var alertsEntry = AccountEntryFlow()
    @State private var statusCache = HostStatusCache()
    @State private var actionError: DisplayedError?
    /// 這支裝置剛做過購買或恢復購買。冷啟動時 Plus 狀態讀回來也是 hasPlus 由 false 變 true,
    /// 但那不是剛開通,不能把 `purrdr://plus` 剛開的 Plus 頁收掉(訂閱管理入口在那裡,App Store 3.1.2)。
    @State private var plusTracker = PlusActivationTracker()

    /// 新增主機引導完成、刪除主機後回到根頁;連線設定與配對完成改退回上一層(`flow.finish(_:)`)。
    private func finish() {
        flow.path = []
    }

    var body: some View {
        NavigationStack(path: $flow.path) {
            SettingsRootView(hosts: hosts, member: member, hasPlus: hasPlus, flow: flow, actionError: actionError, settings: settings)
                // 共用頂列(#500、#616):大標題「設定」,右上只有「＋」(新增主機);沒有電腦圖示選單與頭像。
                .topBarPage(topBarContent)
                .navigationDestination(for: SettingsRoute.self) { destination($0) }
        }
        .onAppear {
            flow.attach(interruptions)
            flow.settingsTabShown(isSelected)
        }
        .onChange(of: isSelected) { _, selected in
            flow.settingsTabShown(selected)
            if !selected { closeModals() }
        }
        .onChange(of: flow.upgradePromptHost) { _, id in
            guard let id else { return }
            flow.upgradePromptHost = nil
            submitUpgradePrompt(id)
        }
        // 主機狀態跟聊天列表同一份更新來源(每台主機的 `HostUpdates`):聊天 tab 的即時更新在 tab 切走時會停,
        // 設定顯示期間(前景且選中)自己掛上去,列與詳細頁的狀態才會隨斷線、恢復、備援變動。
        .task(id: StatusRunKey(active: scenePhase == .active, selected: isSelected, lists: hosts.agentList.runKey)) {
            guard scenePhase == .active, isSelected else { return }
            await hosts.runHostStatus()
        }
        .loginShellCover(flow: flow, hosts: hosts)
        .hostTaskSheets(flow: flow, hosts: hosts)
        // 帳號的對話框(帳號通知)掛在堆疊外層:掛在會被推入頁蓋住的頁面上就不會出現;登入 sheet 開著時由 sheet 自己處理。
        .accountEntryAlerts(model: member, entry: $alertsEntry, isActive: flow.isOnAccount && !flow.isSignInPresented)
        // 登入、加入是 sheet(任務型流程,#1263):做完或關閉都回原頁,不在設定堆疊上多推層。
        .sheet(isPresented: $flow.isSignInPresented) { SignInSheet(model: member, plus: plus).interruptionTask() }
        // 安裝、更新主機服務也是 sheet(P12、#1264):做完或關閉都回主機服務頁。
        .sheet(isPresented: Binding(get: { flow.hostServiceInstallHost != nil }, set: { if !$0 { flow.hostServiceInstallHost = nil } })) {
            if let id = flow.hostServiceInstallHost { hostServiceInstallSheet(id) { flow.hostServiceInstallHost = nil }.interruptionTask() }
        }
        .onChange(of: member.phase) { _, phase in if phase == .signedOut { flow.accountSignedOut() } }
        .onChange(of: plus?.isWorking == true) { _, working in
            plusTracker.workChanged(isWorking: working, hasPlus: hasPlus)
        }
        .onChange(of: hasPlus) { previous, current in
            if plusTracker.hasPlusChanged(from: previous, to: current) { flow.plusActivated() }
        }
        .onChange(of: hosts.hosts.map(\.id)) { _, ids in flow.pruneMissingHosts(existing: Set(ids)) }
        .onChange(of: hosts.hosts.map { [$0.id: Set($0.connections.map(\.id))] }) { _, entries in
            flow.pruneMissingConnections(existing: entries.reduce(into: [:]) { $0.merge($1) { first, _ in first } })
        }
        .externalEntryAlert(flow: flow)
        .onAppear(perform: openPendingImport)
        .onChange(of: importURL) { openPendingImport() }
        .onAppear(perform: openPendingHostService)
        .onChange(of: hostServiceID) { openPendingHostService() }
        .onAppear(perform: openPendingAdd)
        .onChange(of: addHost) { openPendingAdd() }
        .onAppear(perform: openPendingAllUsage)
        .onChange(of: openAllUsage) { openPendingAllUsage() }
        .onAppear(perform: openPendingAgents)
        .onChange(of: openAgentsHostID) { openPendingAgents() }
        .onAppear(perform: openPendingHerdr)
        .onAppear(perform: openPendingADE)
        .onChange(of: openHerdrHostID) { openPendingHerdr() }
        .onChange(of: openADEPage) { openPendingADE() }
        .onAppear(perform: openPendingConnections)
        .onChange(of: openConnectionsHostID) { openPendingConnections() }
        .onAppear(perform: openPendingHost)
        .onChange(of: openHostID) { openPendingHost() }
        .onAppear(perform: openPendingAccount)
        .onAppear(perform: openPendingPlus)
        .onChange(of: openAccountPage) { openPendingAccount() }
        .onChange(of: openPlusPage) { openPendingPlus() }
    }

    // MARK: - 帳號

    private var hasPlus: Bool {
        AccountState(authentication: member.phase.isSignedIn ? .signedIn : .signedOut, plus: plus?.plusStatus ?? .none).hasPlus
    }

    /// 設定 tab 的 Purrdr Plus 頁(`purrdr://plus` 也開這頁,ADR-0030):功能列只是說明。
    private var plusFeatures: PlusFeatureLinks {
        PlusFeatureLinks(
            status: PlusFeatureStatus(
                notifyingHostCount: hosts.hostPushes.notifyingHostNames.count,
                deviceCount: hosts.pushDevices.flatMap { $0.hasLoaded ? $0.devices.count : nil }))
    }

    private var accountPage: some View {
        MemberContent(
            model: member, plus: plus, pushes: hosts.hostPushes, pushDevices: hosts.pushDevices, hosts: hosts,
            hostSync: hostSync, isPlusOpen: flow.path.last == .plus, openPlus: { flow.path.append(.plus) },
            signIn: { flow.requestSignIn() })
            .appPageContentWidth()
            // 通知區塊依主機服務版本判斷 HTTPS 主機能不能開。
            .task { await hosts.checkHostServiceVersions() }
    }

    private var topBarContent: TopBarContent {
        TopBarContent(
            tab: .settings, title: "Settings",
            plus: AnyView(TopBarPlusButton(title: "Add Host", identifier: "hosts.add") { flow.path.append(.addHost) }))
    }

    // MARK: - 主機詳細頁

    @ViewBuilder
    private func hostDetail(_ selection: HostSelection) -> some View {
        if let overview = hosts.overview(for: selection) {
            HostOverviewView(
                hosts: hosts, overview: overview, statusCache: statusCache, actionError: actionError,
                member: member,
                flow: flow, confirmRemoval: { confirmDeletion($0, removingHostService: $1) },
                openAccount: { flow.requestSignIn() },
                openRoute: { flow.path.append($0) })
                // 換主機就重新建立(用量區與主機服務各自的 model 屬於那台主機)。
                .id(overview.host)
                .appPageContentWidth()
                .navigationTitle(overview.name)
                .hidesCollapsedTitle()
        }
    }

    // MARK: - 安裝／更新主機服務 sheet

    private func submitUpgradePrompt(_ hostID: UUID) {
        let id = AppInterruptionID.hostServiceUpgrade(hostID)
        let center = interruptions
        center.submit(id, content: InterruptionContent(
            kind: .decision, summary: String(localized: "Update the Host Service"),
            view: { AnyView(hostServiceInstallSheet(hostID) { center.resolve(id) }) },
            dismissed: { center.resolve(id) }))
    }

    private func closeModals() {
        flow.closeModals()
        interruptions.withdraw(where: \.isHostServiceUpgrade)
    }

    @ViewBuilder
    private func hostServiceInstallSheet(_ id: UUID, close: @escaping @MainActor () -> Void) -> some View {
        if let installer = hosts.hosts.first(where: { $0.id == id }).flatMap({ hosts.hostServiceInstaller(for: $0) }) {
            NavigationStack {
                HostServiceInstallScreen(
                    installer: installer, system: hosts.hosts.first(where: { $0.id == id })?.operatingSystem,
                    workingAgentCount: { @MainActor in hosts.workingAgentCount(on: id) }
                ) {
                    close()
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { close() }
                            .accessibilityIdentifier("hostServiceInstall.close")
                    }
                }
            }
        } else {
            // 沒有安裝器:不留空白 sheet,說明並給關閉。
            NavigationStack {
                SettingsPageUnavailable()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { close() }
                        }
                    }
            }
        }
    }

    // MARK: - 導覽目的地

    private func destination(_ route: SettingsRoute) -> some View {
        Group {
            switch route {
            case .host(let selection):
                hostDetail(selection)
            case .addHost:
                AddHostGuideScreen(make: hosts.screens.makeAddHostGuide) { _ in
                    finish()  // 主機在存好時已登記(onAdded)
                } onAdded: { hosts.didSave($0) } hostPush: { id in
                    hosts.hostPushes.first { $0.host == .host(id) }
                } onPair: { flow.openPairing(of: $0) }
                .registered(in: flow)
            case .importGuide(let url):
                AddHostGuideScreen(make: { (try? hosts.screens.makeImportGuide(url)) ?? hosts.screens.makeAddHostGuide() }) { _ in
                    finish()
                } onAdded: { hosts.didSave($0) } hostPush: { id in
                    hosts.hostPushes.first { $0.host == .host(id) }
                } onPair: { flow.openPairing(of: $0) }
                .registered(in: flow)
            case .relayImport(let url):
                RelayImportScreen(
                    decision: hosts.screens.relayImportDecision(for: url), make: hosts.screens.makeRelayPairing,
                    onSaved: { host in
                        hosts.didSave(host)
                        finish()
                    }, onOtherMethods: { flow.path = [.addHost] })
            case .connectionMethods(let id):
                // 連線方式(#1269):清單、排序、目前使用、自動備援;新增與編輯單組連線在 sheet。
                ConnectionMethodsPage(
                    hosts: hosts, hostID: id,
                    onSaved: { statusCache.invalidate($0.id) },
                    onFailure: { actionError = DisplayedError(error: $0) },
                    onEdit: { flow.path.append(.connectionEdit(id, $0)) },
                    onPair: { flow.openPairing(of: id) },
                    confirmHostRemoval: { confirmDeletion($0, removingHostService: $1) }
                )
                .appPageContentWidth()
                .navigationTitle("Connection Methods")
                .hidesCollapsedTitle()
            case .connectionEdit(let id, let connection):
                // 編輯單組連線(#1375):推入頁,左上是系統返回鈕;存好退回連線方式頁。
                ConnectionEditPage(
                    hosts: hosts, hostID: id, connectionID: connection,
                    onSaved: { statusCache.invalidate($0.id) },
                    onFinished: { flow.finish(.connectionEdit(id, connection)) },
                    confirmHostRemoval: { confirmDeletion($0, removingHostService: $1) }
                )
                .appPageContentWidth()
            case .allUsage:
                CrossHostUsageView(
                    model: hosts.screens.crossHostUsage(), display: hosts.usageDisplay,
                    guide: UsageSetupGuide.guide(
                        hosts: hosts.settingsHostSelections.map { ($0, hosts.overview(for: $0)?.name ?? "", hosts.canTurnOnUsageReading(on: $0)) }))
            case .account:
                accountPage
            case .plus:
                if let plus {
                    PlusView(model: plus, member: member, features: plusFeatures)
                } else {
                    SettingsPageUnavailable()
                }
            case .pushDevices:
                if let pushDevices = hosts.pushDevices {
                    PushDevicesView(model: pushDevices, canRename: hasPlus)
                } else {
                    SettingsPageUnavailable()
                }
            case .signInAndDevices:
                if case .signedIn(let signedInMember) = member.phase {
                    SignInAndDevicesView(model: member, member: signedInMember)
                } else {
                    SettingsPageUnavailable()
                }
            case .notifications(let selection):
                HostNotificationsPage(
                    hosts: hosts, host: selection, member: member, openAccount: { flow.requestSignIn() },
                    pair: { flow.openPairing(of: $0) })
                    .navigationTitle("Host Notifications")
                    .hidesCollapsedTitle()
            case .hostService(let id):
                if let models = statusCache.models(for: id, hosts: hosts) {
                    HostServicePage(
                        hosts: hosts, hostID: id, models: models, flow: flow,
                        settings: hosts.member(for: .host(id)).settings(),
                        isReadOnly: hosts.overview(for: .host(id))?.isReadOnlyDevice == true)
                        .navigationTitle("Host Service")
                        .hidesCollapsedTitle()
                } else {
                    SettingsPageUnavailable()
                }
            case .herdrUpdate(let id):
                if let host = hosts.hosts.first(where: { $0.id == id }), let overview = hosts.overview(for: .host(id)) {
                    HerdrPage(hosts: hosts, host: host, overview: overview)
                } else {
                    SettingsPageUnavailable()
                }
            case .ade(let selection, let id):
                ADEPage(host: selection, id: id, hosts: hosts)
            case .nameAndAppearance(let id):
                if let overview = hosts.overview(for: .host(id)) {
                    HostNameAndAppearancePage(
                        hosts: hosts, hostID: id, name: overview.name,
                        close: { flow.finish(.nameAndAppearance(id)) },
                        onRejected: { actionError = DisplayedError($0, category: "Settings", code: "hostName.rejected") },
                        onSaved: { actionError = nil })
                        .navigationTitle("Name & Appearance")
                        .hidesCollapsedTitle()
                } else {
                    SettingsPageUnavailable()
                }
            case .liveActivity:
                if let model = settings.liveActivity {
                    LiveActivitySettingsPage(model: model, settings: settings.model)
                } else {
                    SettingsPageUnavailable()
                }
            case .relayServices:
                // 中繼服務與登入無關(purrdr.host#329):沒登入也能部署、更新、移除。
                if let binding = member.relayBinding {
                    RelayServicesSettingsPage(model: binding, expiry: member.relayTokenExpiry, usage: hosts.screens.relayUsage())
                        .task {
                            binding.load()
                            await member.relayTokenExpiry?.refresh()
                        }
                } else {
                    SettingsPageUnavailable()
                }
            case .relayUsage(let id):
                if let host = hosts.hosts.first(where: { $0.id == id }) {
                    RelayHostUsagePage(model: hosts.screens.relayUsage(), hostID: id, hostName: host.name)
                } else {
                    SettingsPageUnavailable()
                }
            case .offlineContent:
                if let model = settings.offlineContent {
                    OfflineContentSettingsPage(model: model)
                } else {
                    SettingsPageUnavailable()
                }
            case .demoMode:
                if let demo = settings.demo {
                    DemoModeSettingsPage(demo: demo)
                } else {
                    SettingsPageUnavailable()
                }
            case .support:
                SupportSettingsPage(model: settings.model, openWelcome: settings.openWelcome)
            case .about:
                AboutSettingsPage(model: settings.model)
            case .licenses:
                ThirdPartyLicensesView()
            case .importFailed:
                ContentUnavailableView(
                    "Can’t Add This Host", systemImage: "qrcode",
                    description: Text("This link isn’t a Purrdr host, or it was made by a newer version of Purrdr."))
                    .emptyStateLabels()
                    .accessibilityIdentifier("hosts.importFailed")
                    .scrollableEmptyState()
            }
        }
    }

    // MARK: - 移除

    private func confirmDeletion(_ request: HostDeletionRequest, removingHostService: Bool) {
        Task {
            do {
                var outcome = HostDeletionOutcome.removed(hostServiceRemoved: false)
                try await flow.confirmDeletion(of: request) { outcome = try await hosts.delete($0, removingHostService: removingHostService) }
                statusCache.invalidate(request.id)
                // 連不上主機時只刪了 app 內設定:說明主機上的主機服務還在,可以之後到主機上自己移除。
                actionError = outcome.hostServiceLeftBehind
                    ? DisplayedError(
                        String(localized: "Removed from this device, but the host couldn’t be reached, so the host service is still on it."),
                        category: "host", code: "host_service_kept")
                    : nil
                finish()
            } catch {
                actionError = DisplayedError(
                    String(localized: "Couldn’t remove this host from this device. \(error.localizedDescription)"), error: error)
            }
        }
    }

    // MARK: - 從外部開啟

    private func openPendingImport() {
        guard let url = importURL else { return }
        importURL = nil
        closeModals()
        // 帶中繼欄位的配對 QR code:只走中繼配對這一條路,不經 HTTPS 測試頁、不消耗配對碼(#1045)。
        if RelayImportDecision.isRelayLink(url) {
            flow.openExternalImport([.relayImport(url)])
            return
        }
        flow.openExternalImport([(try? hosts.screens.makeImportGuide(url)) != nil ? .importGuide(url) : .importFailed])
    }

    private func openPendingAdd() {
        guard addHost else { return }
        addHost = false
        closeModals()
        flow.path = [.addHost]
    }

    private func openPendingAllUsage() {
        guard openAllUsage else { return }
        openAllUsage = false
        closeModals()
        flow.path = [.allUsage]
    }

    private func openPendingAgents() {
        guard let id = openAgentsHostID else { return }
        openAgentsHostID = nil
        guard hosts.canOpenInSettings(id) else { return }
        closeModals()
        flow.openAgents(of: id)
    }

    private func openPendingHerdr() {
        guard let id = openHerdrHostID else { return }
        openHerdrHostID = nil
        guard hosts.canOpenInSettings(id) else { return }
        closeModals()
        flow.path = [.host(.host(id)), .herdrUpdate(id)]
    }

    private func openPendingADE() {
        guard let request = openADEPage else { return }
        openADEPage = nil
        guard hosts.settingsHostSelections.contains(request.host) else { return }
        closeModals()
        flow.path = [.host(request.host), .ade(request.host, request.ade)]
    }

    private func openPendingConnections() {
        guard let id = openConnectionsHostID else { return }
        openConnectionsHostID = nil
        guard hosts.canOpenInSettings(id) else { return }
        closeModals()
        flow.path = [.host(.host(id)), .connectionMethods(id)]
    }

    private func openPendingAccount() {
        guard openAccountPage else { return }
        openAccountPage = false
        closeModals()
        flow.openAccount(signedOut: member.phase == .signedOut)
    }

    private func openPendingPlus() {
        guard openPlusPage else { return }
        openPlusPage = false
        closeModals()
        flow.openPlus(signedOut: member.phase == .signedOut)
    }

    private func openPendingHostService() {
        guard let id = hostServiceID else { return }
        hostServiceID = nil
        guard hosts.canOpenInSettings(id) else { return }
        closeModals()
        flow.openHostService(of: id)
    }

    private func openPendingHost() {
        guard let id = openHostID else { return }
        openHostID = nil
        guard hosts.canOpenInSettings(id) else { return }
        closeModals()
        flow.path = [.host(.host(id))]
    }
}

/// 設定根頁:帳號卡、主機清單(每台一列,最後一列「新增主機」)與「所有主機用量」。
private struct SettingsRootView: View {
    let hosts: HostsModel
    let member: MemberModel
    let hasPlus: Bool
    let flow: SettingsFlow
    let actionError: DisplayedError?
    let settings: GeneralSettings

    private var generalCategories: [GeneralSettingsCategory] {
        GeneralSettingsCategory.categories(
            hasLiveActivity: settings.liveActivity != nil, hasDemo: settings.demo != nil, hasRelayServices: member.relayBinding != nil,
            hasOfflineContent: settings.offlineContent != nil)
    }

    var body: some View {
        List {
            Group {
                if let message = actionError ?? hosts.loadError {
                    Section {
                        ErrorLabel(message.text, area: "Settings", error: message.descriptor)
                            .font(.footnote) // help:exempt 錯誤訊息,非說明
                            .accessibilityIdentifier("hosts.error")
                    }
                }
                Section {
                    AccountCardRow(member: member, hasPlus: hasPlus, flow: flow)
                }
                Section {
                    if hosts.hasUnrevokedRemovedHost {
                        unrevokedRemovedHostNotice
                    }
                    if hosts.settingsHostSelections.isEmpty {
                        noHostsState
                    }
                    ForEach(hosts.settingsHostSelections, id: \.self) { selection in
                        if let overview = hosts.overview(for: selection) {
                            NavigationLink(value: SettingsRoute.host(selection)) {
                                SettingsHostRow(overview: overview)
                            }
                            .accessibilityIdentifier("settings.host.\(overview.name)")
                        }
                    }
                    Button { flow.path.append(.addHost) } label: {
                        Label("Add Host", systemImage: "plus.circle")
                    }
                    .listAction()
                    .accessibilityIdentifier("settings.addHostRow")
                } header: {
                    Text("Hosts")
                        .foregroundStyle(.palette(.inkSecondary))
                }
                Section {
                    NavigationLink(value: SettingsRoute.allUsage) {
                        Label("Usage", systemImage: "gauge.with.dots.needle.50percent")
                    }
                    .accessibilityIdentifier("hosts.allUsage")
                }
                AppearanceInlineRow(model: settings.model)
                TerminalColorsInlineRow(model: settings.model)
                Section {
                    if let appLock = settings.appLock {
                        AppLockInlineRow(lock: appLock)
                    }
                    ForEach(generalCategories, id: \.self) { category in
                        NavigationLink(value: category.route) {
                            GeneralCategoryLabel(category: category)
                        }
                        .accessibilityIdentifier(category.identifier)
                    }
                } header: {
                    Text("General")
                        .foregroundStyle(.palette(.inkSecondary))
                }
                Section {
                    NavigationLink(value: SettingsRoute.support) {
                        Label("Support", systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("settings.nav.support")
                    NavigationLink(value: SettingsRoute.about) {
                        Label("About", systemImage: "info.circle")
                    }
                    .accessibilityIdentifier("settings.nav.about")
                }
            }
            .listRow()
        }
        .appGroupedList()
        .pullToReload {
            await hosts.agentList.reload()
            await hosts.checkHostServiceVersions()
        }
        .accessibilityIdentifier("settings.root")
    }

    /// 刪掉主機時沒能通知它撤銷這支裝置:一次性提示,按「知道了」就不再出現。
    private var unrevokedRemovedHostNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A removed host couldn’t be told to forget this device. You can remove this device from that host yourself.")
                .font(.subheadline)
                .accessibilityIdentifier("hosts.unrevokedNotice")
            Button("OK") { hosts.dismissUnrevokedRemovedHostNotice() }
                .listAction()
                .accessibilityIdentifier("hosts.unrevokedNotice.dismiss")
        }
    }

    /// 沒有主機時主機區的空狀態:說明與一顆「新增主機」主要按鈕。
    private var noHostsState: some View {
        ContentUnavailableView {
            Label("No Hosts", systemImage: "desktopcomputer")
        } description: {
            Text("Add a host to see its status, usage, and settings here.")
        } actions: {
            Button("Add Host") { flow.path.append(.addHost) }
                .primaryInlineButton()
                .accessibilityIdentifier("settings.addHost")
        }
        .emptyStateLabels()
        .accessibilityIdentifier("hosts.noHost")
        .clearRow()
    }
}

/// 一般設定的一列:圖示加分類名稱。
private struct GeneralCategoryLabel: View {
    let category: GeneralSettingsCategory

    var body: some View {
        switch category {
        case .liveActivity: Label("Live Activity", systemImage: category.systemImage)
        case .relayServices: Label("Relay Services", systemImage: category.systemImage)
        case .offlineContent: Label("Offline Content", systemImage: category.systemImage)
        case .demoMode: Label("Demo Mode", systemImage: category.systemImage)
        }
    }
}

/// 帳號卡(#852):頭像、名稱與一行副標,點了在同一個堆疊推入帳號頁(沒登入是登入／加入頁)。
private struct AccountCardRow: View {
    let member: MemberModel
    let hasPlus: Bool
    let flow: SettingsFlow

    private var card: AccountCardState {
        AccountCardState(phase: member.phase, isWorking: member.isWorking, hasPlus: hasPlus)
    }

    private var signedInMember: Member? {
        if case .signedIn(let signedIn) = member.phase { return signedIn }
        return nil
    }

    var body: some View {
        // 沒登入:登入／加入是 sheet(#1263),不是推入帳號頁。
        if member.phase == .signedOut {
            Button { flow.requestSignIn() } label: { label } // listAction:exempt 帳號卡本身的列樣式
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.accountCard")
                .task { if member.phase == .unknown { await member.restore() } }
        } else {
            NavigationLink(value: SettingsRoute.account) { label }
                .accessibilityIdentifier("settings.accountCard")
                .task { if member.phase == .unknown { await member.restore() } }
        }
    }

    private var label: some View {
        HStack(spacing: 12) {
            AccountAvatar(member: signedInMember)
                .font(.title3)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                title
                    .fontWeight(.semibold)
                subtitle
                    .font(.footnote) // help:exempt 帳號列副標(身分資料),非說明
                    .foregroundStyle(.palette(.inkSecondary))
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var title: some View {
        switch card.title {
        case .name(let name): Text(verbatim: name)
        case .purrdrMember: Text("Purrdr Member")
        case .signInOrJoin: Text("Sign In or Join")
        case .account: Text("Account")
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        switch card.subtitle {
        case .plusActive: Text("Purrdr Plus · Active")
        case .member: Text("Member")
        case .unreachable: Text("Can’t Reach Purrdr")
        case nil: EmptyView()
        }
    }
}

/// 主機清單的一列:圖示、名稱、狀態圓點與一行副標。
private struct SettingsHostRow: View {
    let overview: HostOverview

    var body: some View {
        // 標準 Label:圖示尺寸、文字起點與其他設定列一致(#1417);圖示色由清單的 `.brandIcon` 統一。
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: overview.name)
                HStack(spacing: 6) {
                    HostStatusIndicator(overview: overview)
                    overview.titleText
                        .font(.footnote) // help:exempt 主機狀態文字,非說明
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
        } icon: {
            Image(symbolName: overview.icon.symbol ?? "desktopcomputer")
        }
        .accessibilityElement(children: .combine)
    }
}

/// 進畫面才建立登入 Shell 的主機挑選鈕(換主機掛斷舊 shell、在新主機開新的);預設選進來的那台主機。
private struct LoginShellTool: View {
    let hosts: HostsModel
    @State private var picker: HostPickerModel

    init(hosts: HostsModel, host: HostSelection) {
        self.hosts = hosts
        _picker = State(wrappedValue: hosts.screens.hostPicker(for: .loginShell, preferring: host))
    }

    var body: some View {
        LoginShellScreen(hosts: hosts, picker: picker)
    }
}

/// 每台主機一份的主機服務與已配對裝置 model(詳細頁的主機服務區共用同一份,下拉重新整理才讀得到同樣的資料),
/// 以及 Agent 設定 model(主機頁、Agent 列表與 Agent 詳細頁共用同一份,開關改了各頁同步)。
@MainActor
final class HostStatusCache {
    private var cache: [UUID: HostStatusModels] = [:]
    private var agentSettingsCache: [UUID: HostAgentSettingsModel] = [:]

    /// 已存主機才有(範例主機沒有 Agent 設定)。
    func agentSettings(for selection: HostSelection, hosts: HostsModel) -> HostAgentSettingsModel? {
        guard case .host(let id) = selection else { return nil }
        if let existing = agentSettingsCache[id] { return existing }
        guard let model = hosts.member(for: selection).agentSettings() else { return nil }
        agentSettingsCache[id] = model
        return model
    }

    /// 連線設定存了或主機刪了:丟掉那台的快取,下次用新的連線重建。
    func invalidate(_ id: UUID) {
        cache[id] = nil
        agentSettingsCache[id] = nil
    }

    /// 已存且已確認的主機(HTTPS 與 SSH 橋接)才有。
    func models(for id: UUID, hosts: HostsModel) -> HostStatusModels? {
        if let existing = cache[id] { return existing }
        guard let connection = hosts.hostStatusConnection(for: id), let host = hosts.hosts.first(where: { $0.id == id }) else { return nil }
        let name = host.name
        let models = HostStatusModels(
            connection: connection, readOnly: hosts.readOnlyTracker(for: id), hostName: name, appEnvironment: hosts.appEnvironment,
            possibleOrphan: { [weak hosts] in hosts?.possibleOrphanDevices.contains(id) ?? false },
            acknowledgeOrphan: { [weak hosts] in hosts?.acknowledgePossibleOrphan(on: id) },
            onHostServiceUpdated: { [weak hosts] version in await hosts?.hostServiceDidUpdate(id, to: version) })
        cache[id] = models
        return models
    }
}

/// 目的頁取不到它要的資料時(例如主機已被移除):說明原因,不留空白頁(#1145)。
/// 主機被移除會由 `SettingsFlow.pruneMissingHosts` 退回上一層。
struct SettingsPageUnavailable: View {
    var body: some View {
        ContentUnavailableView(
            "This Page Isn’t Available", systemImage: "questionmark.folder",
            description: Text("The host may have been removed. Go back to continue."))
            .emptyStateLabels()
            .accessibilityIdentifier("settings.pageUnavailable")
            .scrollableEmptyState()
    }
}

extension View {
    /// 登入 Shell 全螢幕(#1266):不在 path 上,不用為它隱藏 tab bar。macOS 沒有全螢幕 cover,原樣不動(只有 `swift test` 會編到)。
    @ViewBuilder
    fileprivate func loginShellCover(flow: SettingsFlow, hosts: HostsModel) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: Binding(get: { flow.loginShell != nil }, set: { if !$0 { flow.closeLoginShell() } })) {
            if let selection = flow.loginShell {
                NavigationStack {
                    LoginShellTool(hosts: hosts, host: selection)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Close", systemImage: "xmark") { flow.closeLoginShell() }
                                    .iconMonochrome()
                                    .accessibilityIdentifier("loginShell.close")
                            }
                        }
                }
                .interruptionTask()
            }
        }
        #else
        self
        #endif
    }
}

extension View {
    /// 配對引導是任務型流程(ADR-0025 補遺、#1266):用 sheet,sheet 內自己的堆疊;結束或關閉都回到原頁(path 不動)。
    fileprivate func hostTaskSheets(flow: SettingsFlow, hosts: HostsModel) -> some View {
        sheet(isPresented: Binding(get: { flow.pairingHost != nil }, set: { if !$0 { flow.pairingHost = nil } })) {
            if let id = flow.pairingHost {
                NavigationStack {
                    AddHostGuideScreen(
                        make: {
                            hosts.hosts.first { $0.id == id }.flatMap { try? hosts.screens.makePairingGuide(for: $0) } ?? hosts.screens.makeAddHostGuide()
                        }
                    ) { _ in
                        flow.pairingHost = nil
                    } onAdded: { hosts.didSave($0) } hostPush: { id in
                        hosts.hostPushes.first { $0.host == .host(id) }
                    } onPair: { flow.openPairing(of: $0) }
                    .registered(in: flow)
                    .toolbar { SheetCloseToolbar(identifier: "guide.close") { flow.pairingHost = nil } }
                }
                .interruptionTask()
            }
        }
    }
}
