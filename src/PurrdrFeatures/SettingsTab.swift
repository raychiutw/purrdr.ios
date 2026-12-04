import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import SwiftUI

/// 設定 tab(#851、ADR-0025):根頁依序是主機清單(每台一列,含狀態)與「所有主機用量」;帳號與一般設定在後續票加入。
///
/// 頂列只有大標題「設定」與右上「＋」(新增主機),沒有電腦圖示選單。點主機推入它的詳細頁(第 2 層,標題是主機名稱);
/// 在設定瀏覽主機不改選取中主機與目前主機。新增主機引導與子頁在同一個 `NavigationStack` 內 push,不疊 sheet。
struct SettingsTab: View {
    let hosts: HostsModel
    let member: MemberModel
    /// 主機同步要有 Purrdr Plus(#742):主機詳細頁的主機同步列用它判斷;Plus 關閉的版本是 `nil`。
    let plus: SubscriptionModel?
    let hostSync: HostSyncModel?
    /// 等著匯入的主機分享連結(深層連結帶進來的);開啟後清掉。
    @Binding var importURL: URL?
    /// 等著開編輯頁的主機(點了主機服務通知);開啟後清掉。
    @Binding var editHostID: UUID?
    /// 要直接開新增主機引導(Agent 列表空狀態的「新增主機」);開啟後清掉。
    @Binding var addHost: Bool
    /// 要直接開所有主機用量頁(點了方案用量通知或聊天面板的入口);開啟後清掉。
    @Binding var openAllUsage: Bool
    /// 要直接開某台主機的詳細頁(`purrdr://settings/host/<id>`);開啟後清掉。
    @Binding var openHostID: UUID?
    let openAccount: () -> Void

    @State private var flow = SettingsFlow()
    @State private var statusCache = HostStatusCache()
    @State private var actionError: DisplayedError?

    /// 存好或完成引導後回到根頁。
    private func finish() {
        flow.path = []
    }

    var body: some View {
        NavigationStack(path: $flow.path) {
            content
                // 共用頂列(#500、#616):大標題「設定」,右上只有「＋」(新增主機);沒有電腦圖示選單與頭像。
                .topBarPage(topBarContent)
                .navigationDestination(for: SettingsRoute.self) { destination($0) }
        }
        .tabBarHidden(for: flow.path)
        .onAppear(perform: openPendingImport)
        .onChange(of: importURL) { openPendingImport() }
        .onAppear(perform: openPendingEditor)
        .onChange(of: editHostID) { openPendingEditor() }
        .onAppear(perform: openPendingAdd)
        .onChange(of: addHost) { openPendingAdd() }
        .onAppear(perform: openPendingAllUsage)
        .onChange(of: openAllUsage) { openPendingAllUsage() }
        .onAppear(perform: openPendingHost)
        .onChange(of: openHostID) { openPendingHost() }
    }

    private var topBarContent: TopBarContent {
        TopBarContent(
            tab: .settings, title: "Settings",
            plus: AnyView(TopBarPlusButton(title: "Add Host", identifier: "hosts.add") { flow.path.append(.addHost) }))
    }

    @ViewBuilder
    private var content: some View {
        if hosts.settingsHostSelections.isEmpty {
            ContentUnavailableView {
                Label("No Hosts", systemImage: "desktopcomputer")
            } description: {
                Text("Add a host to see its status, usage, and settings here.")
            } actions: {
                Button("Add Host") { flow.path.append(.addHost) }
                    .primaryInlineButton()
                    .accessibilityIdentifier("settings.addHost")
            }
            .accessibilityIdentifier("hosts.noHost")
        } else {
            SettingsRootView(hosts: hosts, flow: flow, actionError: actionError)
        }
    }

    // MARK: - 主機詳細頁

    @ViewBuilder
    private func hostDetail(_ selection: HostSelection) -> some View {
        if let overview = hosts.overview(for: selection) {
            HostOverviewView(
                hosts: hosts, overview: overview, statusCache: statusCache, actionError: actionError,
                member: member, plus: plus, hostSync: hostSync,
                flow: flow, confirmRemoval: confirmDeletion,
                openAccount: openAccount,
                openRoute: { flow.path.append($0) })
                // 換主機就重新建立(用量區與主機服務各自的 model 屬於那台主機)。
                .id(overview.host)
                .appPageContentWidth()
                .navigationTitle(overview.name)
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
            case .importGuide(let url):
                AddHostGuideScreen(make: { (try? hosts.screens.makeImportGuide(url)) ?? hosts.screens.makeAddHostGuide() }) { _ in
                    finish()
                } onAdded: { hosts.didSave($0) } hostPush: { id in
                    hosts.hostPushes.first { $0.host == .host(id) }
                } onPair: { flow.openPairing(of: $0) }
            case .pairGuide(let id):
                AddHostGuideScreen(
                    make: {
                        hosts.hosts.first { $0.id == id }.flatMap { try? hosts.screens.makePairingGuide(for: $0) } ?? hosts.screens.makeAddHostGuide()
                    }
                ) { _ in
                    finish()
                } onAdded: { hosts.didSave($0) } hostPush: { id in
                    hosts.hostPushes.first { $0.host == .host(id) }
                } onPair: { flow.openPairing(of: $0) }
            case .connectionSettings:
                // 連線設定:連線方式、位址、登入、配對碼與測試連線;名稱與圖示在詳細頁改。
                HostEditorView(
                    model: hosts.screens.makeEditor(editing: route.hostID.flatMap { id in hosts.hosts.first { $0.id == id } }),
                    showsIdentity: false
                ) { host in
                    hosts.didSave(host)
                    finish()
                } onIconSaved: {
                    finish()
                }
                .appPageContentWidth()
            case .hostServiceUpdate(let id):
                if let row = hosts.rows.first(where: { $0.id == id }), let version = row.hostServiceUpdate,
                    let commands = row.hostServiceUpdateCommands
                {
                    HostServiceUpdateView(hostName: row.title, version: version, commands: commands) {
                        hosts.dismissHostServiceUpdate(for: id)
                        flow.path.removeLast()
                    }
                    .appPageContentWidth()
                }
            case .hostServiceInstall(let id):
                if let installer = hosts.hosts.first(where: { $0.id == id }).flatMap({ hosts.hostServiceInstaller(for: $0) }) {
                    HostServiceInstallScreen(
                        installer: installer, workingAgentCount: { @MainActor in hosts.workingAgentCount(on: id) }
                    ) { flow.path.removeLast() }
                        .appPageContentWidth()
                }
            case .share(let id):
                if let host = hosts.hosts.first(where: { $0.id == id }), let link = hosts.shareLink(for: id) {
                    HostShareView(name: host.name, link: link)
                        .appPageContentWidth()
                }
            case .loginShell(let selection):
                LoginShellTool(hosts: hosts, host: selection)
            case .allUsage:
                CrossHostUsageView(model: hosts.screens.crossHostUsage(), display: hosts.usageDisplay)
            case .notifications(let selection):
                HostNotificationsPage(
                    hosts: hosts, host: selection, member: member, openAccount: openAccount,
                    pair: { flow.path.append(.pairGuide($0)) })
                    .navigationTitle("Notifications")
            case .agents(let selection):
                if let model = statusCache.agentSettings(for: selection, hosts: hosts) {
                    HostAgentsPage(host: selection, model: model, integration: hosts.member(for: selection).agentIntegrationModel())
                        .navigationTitle("Agent")
                }
            case .agent(let selection, let agent):
                if let model = statusCache.agentSettings(for: selection, hosts: hosts) {
                    HostAgentDetailPage(
                        agent: agent, model: model, integration: hosts.member(for: selection).agentIntegrationModel(),
                        claudeHooks: route.hostID.flatMap { statusCache.models(for: $0, hosts: hosts)?.claudeHooks },
                        isReadOnly: hosts.overview(for: selection)?.status == .readOnly)
                        .navigationTitle(Text(verbatim: model.row(for: agent)?.name ?? agent.canonicalName))
                }
            case .hostService(let id):
                if let models = statusCache.models(for: id, hosts: hosts) {
                    HostServicePage(hosts: hosts, hostID: id, models: models)
                        .navigationTitle("Host Service")
                }
            case .pairedDevices(let id):
                if let devices = statusCache.models(for: id, hosts: hosts)?.pairedDevices {
                    PairedDevicesPage(model: devices)
                        .navigationTitle("Paired Devices")
                }
            case .hostName(let id):
                if let overview = hosts.overview(for: .host(id)) {
                    HostNamePage(hosts: hosts, hostID: id, name: overview.name) { flow.path.removeLast() }
                        .navigationTitle("Name")
                }
            case .appearance(let id):
                if let overview = hosts.overview(for: .host(id)) {
                    let settings = hosts.member(for: .host(id)).settings()
                    HostAppearancePage(
                        hosts: hosts, hostID: id, settings: settings,
                        canChangeHostSettings: HostHomeLayout.showsAdvanced(overview, settings: settings),
                        isReadOnly: overview.status == .readOnly)
                        .navigationTitle("Appearance")
                }
            case .advanced(let id):
                if let overview = hosts.overview(for: .host(id)) {
                    HostAdvancedPage(settings: hosts.member(for: .host(id)).settings(), isReadOnly: overview.status == .readOnly)
                        .navigationTitle("Advanced")
                }
            case .importFailed:
                ContentUnavailableView(
                    "Can’t Add This Host", systemImage: "qrcode",
                    description: Text("This link isn’t a Purrdr host, or it was made by a newer version of Purrdr."))
                    .accessibilityIdentifier("hosts.importFailed")
            }
        }
        // 主機編輯器的「測試連線」也可能遇到 check mode。
        .tailscaleCheckPrompt(hosts.tailscaleCheck)
    }

    // MARK: - 移除

    private func confirmDeletion(_ request: HostDeletionRequest) {
        Task {
            do {
                try await flow.confirmDeletion(of: request) { try await hosts.delete($0) }
                actionError = nil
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
        flow.path = [(try? hosts.screens.makeImportGuide(url)) != nil ? .importGuide(url) : .importFailed]
    }

    private func openPendingAdd() {
        guard addHost else { return }
        addHost = false
        flow.path = [.addHost]
    }

    private func openPendingAllUsage() {
        guard openAllUsage else { return }
        openAllUsage = false
        flow.path = [.allUsage]
    }

    private func openPendingEditor() {
        guard let id = editHostID else { return }
        editHostID = nil
        flow.openEditor(of: id)
    }

    private func openPendingHost() {
        guard let id = openHostID else { return }
        openHostID = nil
        guard hosts.hosts.contains(where: { $0.id == id }) else { return }
        flow.path = [.host(.host(id))]
    }
}

/// 設定根頁:主機清單(每台一列,最後一列「新增主機」)與「所有主機用量」。
private struct SettingsRootView: View {
    let hosts: HostsModel
    let flow: SettingsFlow
    let actionError: DisplayedError?

    @Environment(\.usageSections) private var usage

    var body: some View {
        List {
            Group {
                Section {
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
                        .foregroundStyle(.secondaryText)
                }
                if usage != nil, hosts.hasAnyPlanUsageSource {
                    Section {
                        NavigationLink(value: SettingsRoute.allUsage) {
                            HostRowLabel(title: "Usage on All Hosts")
                        }
                        .accessibilityIdentifier("hosts.allUsage")
                    }
                }
                if let message = actionError ?? hosts.loadError {
                    Section {
                        ErrorLabel(message.text, area: "Settings", error: message.descriptor)
                            .font(.footnote)
                            .accessibilityIdentifier("hosts.error")
                    }
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .accessibilityIdentifier("settings.root")
    }
}

/// 主機清單的一列:圖示、名稱、狀態圓點與一行副標。
private struct SettingsHostRow: View {
    let overview: HostOverview

    var body: some View {
        HStack(spacing: 12) {
            HostIconBadge(overview.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: overview.name)
                HStack(spacing: 6) {
                    HostStatusIndicator(status: overview.status)
                    overview.status.titleText
                        .font(.footnote)
                        .foregroundStyle(.secondaryText)
                }
            }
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

    /// 已配對 HTTPS 主機才有。
    func models(for id: UUID, hosts: HostsModel) -> HostStatusModels? {
        if let existing = cache[id] { return existing }
        guard let connection = hosts.hostStatusConnection(for: id), let host = hosts.hosts.first(where: { $0.id == id }) else { return nil }
        let name = host.name
        let models = HostStatusModels(connection: connection, hostName: name)
        cache[id] = models
        return models
    }
}
