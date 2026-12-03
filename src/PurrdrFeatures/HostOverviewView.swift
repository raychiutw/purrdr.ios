import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import SwiftUI

/// 主機 tab 的單台主機首頁(#392、#742,方案 B「攤平首頁」):一頁長 List,區塊由上到下依常用度
/// (連線狀態、用量、主機通知、Agent、工具、主機服務、主機、主機同步、移除主機)。順序與出現與否由 `HostHomeLayout` 決定。
/// 最深 2 階:常用的開關直接在首頁,低頻的收進展開列;只有登入 Shell、分享、連線設定、更新說明與用量擷取是第 2 階的子頁。
struct HostOverviewView: View {
    let hosts: HostsModel
    let overview: HostOverview
    let statusCache: HostStatusCache
    let actionError: DisplayedError?
    let member: MemberModel
    /// Purrdr Plus 關閉的版本(#678)沒有訂閱模型,也就沒有主機同步。
    let plus: SubscriptionModel?
    let hostSync: HostSyncModel?
    /// 移除主機的確認狀態與動作;確認對話框掛在「Remove Host」按鈕上,讓它錨定在觸發的按鈕(#625)。
    let flow: HostListFlow
    let confirmRemoval: (HostDeletionRequest) -> Void
    let openAccount: () -> Void
    let openRoute: (HostRoute) -> Void

    @Environment(\.usageSections) private var usage
    /// 用量區的下拉重新查詢(#743):整頁的 `.refreshable` 轉給用量區的 model。
    @State private var usageRefresh = UsageRefreshHandle()

    private var hostID: UUID? {
        if case .host(let id) = overview.host { return id }
        return nil
    }

    private var isReadOnly: Bool { overview.status == .readOnly }

    private var hasSync: Bool { hostSync != nil && plus != nil }

    var body: some View {
        List {
            Group {
                ForEach(HostHomeLayout.sections(for: overview, hasSync: hasSync), id: \.self) { section in
                    sectionView(section)
                }
                if let message = actionError ?? hosts.loadError {
                    Section {
                        ErrorLabel(message.text, area: "HostOverview", error: message.descriptor)
                            .font(.footnote)
                            .accessibilityIdentifier("hosts.error")
                    }
                }
            }
            // 列底色要套在列的容器上(套在 List 上不會傳給列):深色的卡片才會比頁面亮(#392、設計稿第 15 組)。
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("sheet.hosts")
        // Agent 整合的同意畫面(#828):每台主機同意一次;對話框在整頁上,不在區塊裡。
        .agentIntegrationConsent(hostID.flatMap { hosts.member(for: .host($0)).agentIntegrationModel() })
        // 開某台主機的通知前確認(安裝外掛);對話框在整頁上,不在區塊裡。
        .hostPushConfirmation(pushState.map { [$0] } ?? [])
        .refreshable {
            if let hostID { await statusCache.models(for: hostID, hosts: hosts)?.refresh() }
            await hosts.refreshOverviewFacts()
            await usageRefresh.refresh()
        }
        .task {
            await hosts.checkHostServiceVersions()
            await hosts.refreshOverviewFacts()
        }
        .onChange(of: needsHostServiceUpgrade, initial: true) { _, needsUpgrade in
            promptHostServiceUpgradeOnce(needsUpgrade: needsUpgrade)
        }
    }

    private var needsHostServiceUpgrade: Bool {
        guard let hostID, let content = statusCache.models(for: hostID, hosts: hosts)?.hostService?.content else { return false }
        return HostHomeLayout.needsHostServiceUpgrade(content: content)
    }

    /// 既有使用者的舊主機:第一次看到太舊時自動開更新頁,之後只能從「安裝或更新主機服務」自己再開(#779)。
    private func promptHostServiceUpgradeOnce(needsUpgrade: Bool) {
        guard let hostID, hosts.shouldAutoPromptHostServiceUpgrade(for: hostID, needsUpgrade: needsUpgrade) else { return }
        hosts.markHostServiceUpgradePrompted(hostID)
        openRoute(.hostServiceInstall(hostID))
    }

    @ViewBuilder
    private func sectionView(_ section: HostHomeSection) -> some View {
        switch section {
        case .status:
            HostStatusRow(overview: overview, retry: retry, pair: pair, update: { if let hostID { openRoute(.connectionSettings(hostID)) } })
        case .usage:
            if let usage {
                HostUsageSection(model: usage.planUsage(overview.host, nil), refresh: usageRefresh)
                    .id(UsageSectionIdentity(host: overview.host, enabled: hosts.enabledAgents(on: overview.host)))
                if hosts.hasAnyPlanUsageSource {
                    Section {
                        NavigationLink(value: HostRoute.allUsage) {
                            HostRowLabel(title: "Usage on All Hosts")
                        }
                        .accessibilityIdentifier("hosts.allUsage")
                    }
                }
            }
        case .notifications:
            if HostAccountRequirement.needsSignIn(.notifications, phase: member.phase) || pushState != nil {
                HostNotificationsSection(
                    hosts: hosts, host: overview.host, phase: member.phase, openAccount: openAccount,
                    pair: { openRoute(.pairGuide($0)) })
            }
        case .agents:
            if let hostID, let model = hosts.member(for: .host(hostID)).agentSettings() {
                HostAgentsSection(
                    model: model, integration: hosts.member(for: .host(hostID)).agentIntegrationModel(), isReadOnly: isReadOnly)
            }
        case .tools:
            toolsSection
        case .hostService:
            if let hostID, let models = statusCache.models(for: hostID, hosts: hosts) {
                hostService(hostID, models)
            }
        case .host:
            if let hostID {
                HostIdentitySection(
                    hosts: hosts, hostID: hostID, overview: overview, settings: hosts.member(for: .host(hostID)).settings(),
                    isReadOnly: isReadOnly, openConnectionSettings: { openRoute(.connectionSettings(hostID)) })
            }
        case .sync:
            if let hostSync, let plus {
                HostSyncHomeSection(model: hostSync, plus: plus, member: member, hasPlus: hasPlus(plus), openAccount: openAccount)
            }
        case .remove:
            if let hostID { removeSection(hostID) }
        }
    }

    private func hasPlus(_ plus: SubscriptionModel) -> Bool {
        AccountState(authentication: member.phase.isSignedIn ? .signedIn : .signedOut, plus: plus.plusStatus).hasPlus
    }

    private var pushState: HostPush? { hosts.hostPushes.first { $0.host == overview.host } }

    // MARK: - 工具(登入 Shell、分享)

    private var toolsSection: some View {
        Section {
            if overview.showsLoginShell {
                if case .offline = overview.status {
                    HostRowLabel(title: "Login Shell", subtitle: "Available once connected")
                        .foregroundStyle(.secondaryText)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("hosts.tool.loginShell.unavailable")
                } else {
                    NavigationLink(value: HostRoute.loginShell) {
                        HostRowLabel(title: "Login Shell")
                    }
                    .accessibilityIdentifier("hosts.tool.loginShell")
                }
            }
            if let hostID, HostHomeLayout.showsShare(overview) {
                NavigationLink(value: HostRoute.share(hostID)) {
                    HostRowLabel(title: "Share…")
                }
                .accessibilityIdentifier("hosts.share")
            }
        } header: {
            Text("Tools")
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: - 主機服務(已配對的 HTTPS 主機):版本、更新、已配對裝置都在這一區

    @ViewBuilder
    private func hostService(_ id: UUID, _ models: HostStatusModels) -> some View {
        if let service = models.hostService {
            HostServiceSection(model: service) {
                // 有新版時:說明怎麼在主機上更新(#198;太舊不能從 app 管理的主機只有這個入口,能管理的也可以照指令自己更新)。
                if let row = hosts.rows.first(where: { $0.id == id }), row.hostServiceUpdate != nil, row.hostServiceUpdateCommands != nil {
                    NavigationLink(value: HostRoute.hostServiceUpdate(id)) {
                        Label("How to Update the Host Service", systemImage: "arrow.up.circle")
                    }
                    .accessibilityIdentifier("hosts.update.\(id.uuidString)")
                }
                // 沒裝、太舊或連不上時(不再退回舊腳本):同一個檢查、同意、安裝流程(#778)。
                if HostHomeLayout.offersHostServiceInstall(
                    content: service.content,
                    hasInstaller: hosts.hosts.first(where: { $0.id == id }).flatMap({ hosts.hostServiceInstaller(for: $0) }) != nil)
                {
                    NavigationLink(value: HostRoute.hostServiceInstall(id)) {
                        Label("Install or Update the Host Service", systemImage: "arrow.down.circle")
                    }
                    .accessibilityIdentifier("hosts.install.\(id.uuidString)")
                }
                if let devices = models.pairedDevices {
                    PairedDevicesDisclosure(model: devices)
                }
            }
        }
        if let claudeHooks = models.claudeHooks {
            ClaudeHooksSection(model: claudeHooks)
        }
    }

    // MARK: - 移除主機

    private func removeSection(_ hostID: UUID) -> some View {
        Section {
            Button("Remove Host", role: .destructive) { flow.requestDeletion(of: hostID, name: overview.name) }
                .destructiveListAction()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("hosts.delete")
                .confirmationDialog(
                    Text("Remove “\(flow.pendingDeletion?.name ?? "")” from This Device?"),
                    isPresented: Binding { flow.pendingDeletion != nil } set: { if !$0 { flow.cancelDeletion() } },
                    titleVisibility: .visible, presenting: flow.pendingDeletion
                ) { request in
                    Button("Remove Host", role: .destructive) { confirmRemoval(request) }
                        .accessibilityIdentifier("hosts.delete.confirm")
                    Button("Cancel", role: .cancel) { flow.cancelDeletion() }
                } message: { _ in
                    Text("This only removes the host from Purrdr. The host itself and the agents on it aren’t affected. Anything Purrdr added for this device on the host is put back.")
                }
        }
    }

    // MARK: - 動作

    private func retry() {
        hosts.agentList.list(for: overview.host)?.retry()
    }

    private func pair() {
        if let hostID { openRoute(.pairGuide(hostID)) }
    }
}

/// 「已配對裝置」展開列(主機服務區裡,#291、#742):展開才列出裝置,標題帶台數。
struct PairedDevicesDisclosure: View {
    let model: PairedDevicesModel
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            PairedDevicesRows(model: model)
        } label: {
            LabeledContent("Paired Devices") {
                if case .loaded(let records) = model.state { Text("\(records.count)") }
            }
            .accessibilityIdentifier("hosts.pairedDevices")
        }
        .task { await model.load() }
    }
}

extension MemberModel.Phase {
    var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }
}

/// 總頁上一列的標題與右側說明(或標題下的副標)。
struct HostRowLabel: View {
    let title: LocalizedStringKey
    var detail: Text?
    var subtitle: LocalizedStringKey?

    var body: some View {
        // 右側說明用系統的 `LabeledContent`(大字級自動換行);標題下的副標是上下兩行。
        if let detail {
            LabeledContent {
                detail
                    .multilineTextAlignment(.trailing)
            } label: {
                Text(title)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondaryText)
                }
            }
            // 列高交給 List 的標準列高(再疊 minHeight 44 會讓主機 tab 的列比設定 tab 高約 22pt,設計稿 Host 是標準列高)。
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 連線狀態列(設計稿 Host):圓點加標題與一行說明,需要處理時下面有動作鈕。
struct HostStatusRow: View {
    let overview: HostOverview
    let retry: () -> Void
    let pair: () -> Void
    let update: () -> Void

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                if overview.showsSkeleton {
                    // 第一次連線、還沒有任何內容:同形狀的狀態卡骨架(#496);重連時保留最後已知的內容。
                    VStack(alignment: .leading, spacing: 10) {
                        SkeletonBlock(height: 18).containerRelativeFrame(.horizontal) { width, _ in width * 0.3 }
                        SkeletonBlock(height: 13).containerRelativeFrame(.horizontal) { width, _ in width * 0.62 }
                    }
                    .skeleton(identifier: "hosts.status.skeleton")
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        indicator
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 2) {
                            title
                                .font(.headline)
                            subtitle
                                .font(.footnote)
                                .foregroundStyle(.secondaryText)
                        }
                    }
                    action
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hosts.status")
        }
    }

    // MARK: 標題

    @ViewBuilder
    private var indicator: some View {
        switch overview.status {
        case .online, .readOnly, .demo:
            Circle().fill(StatusTone.accent.style).frame(width: 8, height: 8).accessibilityHidden(true)
        case .connecting:
            ProgressView().controlSize(.small)
        case .offline, .needsPairing, .needsReconfirmation, .herdrTooOld:
            // 狀態用圖示加文字，不只靠顏色。
            Image(systemName: ErrorLabel.symbolName)
                .font(.caption)
                .foregroundStyle(.red)
                .accessibilityHidden(true)
        }
    }

    private var title: Text {
        switch overview.status {
        case .demo: Text("Demo Host")
        case .connecting: Text("Connecting…")
        case .online: Text("Online")
        case .readOnly: Text("Online · View Only")
        case .offline: Text("Can’t Reach This Host")
        case .needsPairing: Text("Not Paired on This Device")
        case .needsReconfirmation: Text("Check This Host Again")
        case .herdrTooOld(let version): Text("herdr \(version) Is Too Old")
        }
    }

    private var subtitle: Text {
        switch overview.status {
        case .demo: Text("Try Purrdr with sample conversations. Nothing connects to a computer.")
        case .connecting, .online: Text(verbatim: connectionText)
        case .readOnly: Text("This device can only look. It can’t send or answer.")
        case .offline(let message, let last):
            if let last {
                Text("\(message) · Last Connected \(last, format: .dateTime.hour().minute())")
            } else {
                Text(verbatim: message)
            }
        case .needsPairing: Text("This host came from another device. Enter its pairing code to use it here.")
        case .needsReconfirmation: Text("Another device changed this host. Check it before connecting. Nothing is sent until you do.")
        case .herdrTooOld: Text("Purrdr needs herdr 0.9.5 or later.")
        }
    }

    private var connectionText: String { overview.connectionSummary }

    // MARK: 動作

    @ViewBuilder
    private var action: some View {
        switch overview.status {
        case .offline:
            Button("Try Again", action: retry)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("hosts.status.retry")
        case .needsPairing:
            Button("Enter Pairing Code", action: pair)
                .filledProminentButtonStyle()
                .accessibilityIdentifier("hosts.status.pair")
        case .needsReconfirmation:
            Button("Check Host", action: update)
                .filledProminentButtonStyle()
                .accessibilityIdentifier("hosts.status.reconfirm")
        case .herdrTooOld:
            if overview.connection?.usesHostService == true {
                Text("Update herdr on the host.")
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
            } else {
                Button("Update herdr", action: update)
                    .filledProminentButtonStyle()
                    .accessibilityIdentifier("hosts.status.updateHerdr")
            }
        case .demo, .connecting, .online, .readOnly:
            EmptyView()
        }
    }
}

extension HostOverview {
    /// 「Tailscale SSH · herdr 0.9.6」「HTTPS · buildbox.tail1234.ts.net · herdr 0.9.6」。
    /// herdr 版本逐台顯示在這裡(設定 tab 不再顯示,#419);HTTPS 主機也要顯示。
    package var connectionSummary: String {
        var parts: [String] = []
        switch connection {
        case .tailscaleSSH: parts.append(String(localized: "Tailscale SSH"))
        case .openSSH: parts.append(String(localized: "SSH"))
        case .https: parts.append(String(localized: "HTTPS"))
        case nil: break
        }
        if let address {
            parts.append(address.replacingOccurrences(of: "https://", with: ""))
        }
        if let herdrVersion {
            parts.append("herdr \(herdrVersion)")
        }
        return parts.joined(separator: " · ")
    }
}

/// 用量區的身分:換主機或這台主機啟用的 Agent 變了(#477)就重建用量區 model,不查剛關掉的、補查剛打開的。
struct UsageSectionIdentity: Hashable {
    let host: HostSelection
    let enabled: Set<AgentID>
}
