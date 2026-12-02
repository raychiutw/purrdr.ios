import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import SwiftUI

/// 主機 tab(#392、DESIGN.md「主機 tab」):目前選取那台主機的總頁。
///
/// 頂列中間是主機切換選單(多台主機的管理入口,不另做清單頁)、右上新增主機與帳號。
/// 首頁(#742,方案 B)是一頁長 List:連線狀態、用量、主機通知、Agent、工具、主機服務、主機(名稱、連線設定、外觀、進階)、主機同步與移除都在這一頁;
/// 新增主機引導與子頁(登入 Shell、分享、連線設定、更新說明、用量擷取)在同一個 `NavigationStack` 內 push,不疊 sheet,最深 2 階。
struct HostsTab: View {
    let hosts: HostsModel
    let member: MemberModel
    /// 主機同步要有 Purrdr Plus(#742):首頁的主機同步列用它判斷;Plus 關閉的版本是 `nil`。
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
    let openAccount: () -> Void
    let openAddHost: () -> Void

    @State private var flow = HostListFlow()
    @State private var statusCache = HostStatusCache()
    @State private var actionError: DisplayedError?

    /// 存好或完成引導後回到總頁。
    private func finish() {
        flow.path = []
    }

    var body: some View {
        NavigationStack(path: $flow.path) {
            content
                // 共用頂列(#500、#616):大標題「主機」,右側 [電腦圖示｜＋] 與頭像。電腦圖示選單選看哪一台主機(與檔案 tab 同一個選單,
                // 最下面「新增主機…」);選到需要重新確認的主機(#572)直接開編輯頁。沒有搜尋,往下滑收成置中小標題。
                .topBarPage(topBarContent)
                .navigationDestination(for: HostRoute.self) { destination($0) }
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
    }

    private var topBarContent: TopBarContent {
        let picker = hosts.screens.selectedHostPicker()
        return TopBarContent(
            tab: .hosts, title: "Hosts",
            hostScope: .selected(hostName: hosts.overview?.name),
            hostMenu: AnyView(
                HostSelectionMenu(
                    model: picker, addHost: { flow.path.append(.add) },
                    reconfirm: { flow.openEditor(of: $0) })),
            hostIdentifier: "hosts.host",
            plus: AnyView(TopBarPlusButton(title: "Add Host", identifier: "hosts.add") { flow.path.append(.add) }),
            account: AnyView(TopBarAccountButton(member: member, action: openAccount)))
    }

    @ViewBuilder
    private var content: some View {
        if let overview = hosts.overview {
            HostOverviewView(
                hosts: hosts, overview: overview, statusCache: statusCache, actionError: actionError,
                member: member, plus: plus, hostSync: hostSync,
                flow: flow, confirmRemoval: confirmDeletion,
                openAccount: openAccount,
                openRoute: { flow.path.append($0) })
                // 換主機就重新建立(用量區與主機服務各自的 model 屬於那台主機)。
                .id(overview.host)
        } else {
            TabUnavailableView(
                title: "No Hosts", systemImage: "desktopcomputer",
                message: "Add a host to see its status, usage, and settings here.", identifier: "hosts.noHost")
        }
    }

    // MARK: - 導覽目的地

    private func destination(_ route: HostRoute) -> some View {
        Group {
            switch route {
            case .add:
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
                // 連線設定(第 2 階):連線方式、位址、登入、配對碼與測試連線;名稱與圖示在首頁改。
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
            case .loginShell:
                LoginShellTool(hosts: hosts)
            case .allUsage:
                CrossHostUsageView(model: hosts.screens.crossHostUsage(), display: hosts.usageDisplay)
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
        flow.path = [.add]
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
}

/// 進畫面才建立登入 Shell 的主機挑選鈕(換主機掛斷舊 shell、在新主機開新的)。
private struct LoginShellTool: View {
    let hosts: HostsModel
    @State private var picker: HostPickerModel

    init(hosts: HostsModel) {
        self.hosts = hosts
        _picker = State(wrappedValue: hosts.screens.hostPicker(for: .loginShell))
    }

    var body: some View {
        LoginShellScreen(hosts: hosts, picker: picker)
    }
}

/// 每台主機一份的主機服務與已配對裝置 model(首頁的主機服務區共用同一份,下拉重新整理才讀得到同樣的資料)。
@MainActor
final class HostStatusCache {
    private var cache: [UUID: HostStatusModels] = [:]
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
