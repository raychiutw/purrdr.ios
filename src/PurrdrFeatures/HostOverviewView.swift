import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import SwiftUI

/// 設定 tab 的單台主機詳細頁(#392、#742、#851):一頁長 List,區塊由上到下依常用度
/// (連線狀態、用量、主機通知、Agent、工具、主機服務、主機、移除主機)。順序與出現與否由 `HostHomeLayout` 決定。
/// 主機服務、名稱、外觀、進階都是子頁(#855),沒有展開列。
struct HostOverviewView: View {
    let hosts: HostsModel
    let overview: HostOverview
    let statusCache: HostStatusCache
    let actionError: DisplayedError?
    let member: MemberModel
    /// 移除主機的確認狀態與動作;確認對話框掛在「Remove Host」按鈕上,讓它錨定在觸發的按鈕(#625)。
    let flow: SettingsFlow
    let confirmRemoval: (HostDeletionRequest, Bool) -> Void
    let openAccount: () -> Void
    let openRoute: (SettingsRoute) -> Void

    private var hostID: UUID? {
        if case .host(let id) = overview.host { return id }
        return nil
    }

    private var isReadOnly: Bool { overview.status == .readOnly }

    @State private var antigravityUsage: PlanUsageModel?

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: flow.agentsScrollHost, initial: true) {
                    if let hostID, flow.consumeAgentsScroll(of: hostID) {
                        withAnimation { proxy.scrollTo(HostAgentsContent.scrollAnchor, anchor: .top) }
                    }
                }
        }
    }

    private var list: some View {
        List {
            Group {
                if let message = actionError ?? hosts.loadError {
                    Section {
                        ErrorLabel(message.text, area: "HostOverview", error: message.descriptor)
                            .font(.footnote) // help:exempt 錯誤訊息,非說明
                            .accessibilityIdentifier("hosts.error")
                    }
                }
                ForEach(HostHomeLayout.sections(for: overview, content: homeContent), id: \.self) { section in
                    sectionView(section)
                }
            }
            // 列底色要套在列的容器上(套在 List 上不會傳給列):深色的卡片才會比頁面亮(#392、設計稿第 15 組)。
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("sheet.hosts")
        .background {
            Color.clear.modifier(
                AgentHookConsents(
                    statusModels: hostID.flatMap { statusCache.models(for: $0, hosts: hosts) },
                    launcher: hosts.member(for: overview.host).settings()?.codexLauncher, usage: antigravityUsage))
        }
        .refreshable {
            if let hostID { await statusCache.models(for: hostID, hosts: hosts)?.refresh() }
            await hosts.refreshOverviewFacts(for: overview.host)
        }
        .task {
            // 主機服務狀態在首頁就讀一次:舊主機各問一次的自動詢問(#779)靠它;之前只有進子頁才讀,詢問永遠不會觸發。
            if let hostID, let service = statusCache.models(for: hostID, hosts: hosts)?.hostService, service.content == .loading {
                await service.refresh()
            }
            await hosts.checkHostServiceVersions()
            await hosts.refreshOverviewFacts(for: overview.host)
        }
        .onChange(of: needsHostServiceUpgrade, initial: true) { _, needsUpgrade in
            promptHostServiceUpgradeOnce(needsUpgrade: needsUpgrade)
        }
    }

    private var needsHostServiceUpgrade: Bool {
        guard let hostID, let content = statusCache.models(for: hostID, hosts: hosts)?.hostService?.content else { return false }
        return HostHomeLayout.needsHostServiceUpgrade(content: content) && upgradePromptDestination(for: hostID) != nil
    }

    /// 有地方可帶才問:SSH 主機到安裝流程,HTTPS 主機到「怎麼更新」說明頁(A3)。
    private func upgradePromptDestination(for hostID: UUID) -> HostHomeLayout.UpgradePromptDestination? {
        let row = hosts.rows.first { $0.id == hostID }
        let hasInstaller = hosts.hosts.first { $0.id == hostID }.flatMap { hosts.hostServiceInstaller(for: $0) } != nil
        return HostHomeLayout.upgradePromptDestination(
            hasInstaller: hasInstaller, hasUpdateInstructions: row?.hostServiceUpdate != nil && row?.hostServiceUpdateCommands != nil)
    }

    /// 既有使用者的舊主機:第一次看到太舊時自動開更新頁,之後只能從「安裝或更新主機服務」自己再開(#779)。
    private func promptHostServiceUpgradeOnce(needsUpgrade: Bool) {
        guard let hostID, needsUpgrade, hosts.shouldAutoPromptHostServiceUpgrade(for: hostID, needsUpgrade: needsUpgrade),
            let destination = upgradePromptDestination(for: hostID)
        else { return }
        hosts.markHostServiceUpgradePrompted(hostID)
        // 分流在 `SettingsFlow.openUpgradePrompt`:SSH 主機開安裝 sheet,HTTPS 主機到主機服務頁並展開「怎麼更新」(P12)。
        flow.openUpgradePrompt(destination, hostID: hostID)
    }

    @ViewBuilder
    private func sectionView(_ section: HostHomeSection) -> some View {
        switch section {
        case .status:
            HostStatusRow(
                overview: overview, retry: retry, pair: pair, update: { if let hostID { openRoute(.connectionMethods(hostID)) } },
                switchBack: { if let hostID { hosts.switchBackToPreferred(of: hostID) } })
        case .settings:
            settingsSection
        case .agents:
            if let model = statusCache.agentSettings(for: overview.host, hosts: hosts) {
                HostAgentsContent(
                    host: overview.host, model: model, integration: hosts.member(for: overview.host).agentIntegrationModel(),
                    statusModels: hostID.flatMap { statusCache.models(for: $0, hosts: hosts) },
                    settings: hosts.member(for: overview.host).settings(), isReadOnly: isReadOnly,
                    antigravityUsage: $antigravityUsage)
            }
        case .remove:
            if let hostID { removeSection(hostID) }
        }
    }

    /// 畫面層才知道的有無,交給 layout 判斷哪些列、區塊要畫。
    private var homeContent: HostHomeContent {
        HostHomeContent(
            notificationsEntry: HostHomeContent.notificationsEntry(
                needsSignIn: HostAccountRequirement.needsSignIn(.notifications, phase: member.phase), hasPushState: pushState != nil),
            hostServiceModel: hostID.flatMap { statusCache.models(for: $0, hosts: hosts)?.hostService } != nil,
            agentSettingsModel: statusCache.agentSettings(for: overview.host, hosts: hosts) != nil)
    }

    private var pushState: HostPush? { hosts.hostPushes.first { $0.host == overview.host } }

    // MARK: - 合併的設定區塊(#1490)

    private var settingsSection: some View {
        Section {
            ForEach(HostHomeLayout.settingsRows(for: overview, content: homeContent), id: \.self) { row in
                settingsRow(row)
            }
        }
    }

    @ViewBuilder
    private func settingsRow(_ row: HostHomeRow) -> some View {
        switch row {
        case .ade:
            if let value = overview.adeValue { HostADERow(value: value) }
        case .connection:
            if let hostID { HostConnectionSection(hostID: hostID, overview: overview, hosts: hosts) }
        case .notifications:
            HostNotificationsRow(
                host: overview.host,
                status: .resolve(
                    isOn: pushState.map { $0.model.state == .on },
                    needsSignIn: HostAccountRequirement.needsSignIn(.notifications, phase: member.phase)))
        case .fileManagement:
            FileManagementSwitchRow(model: hosts.member(for: overview.host).fileManagementSwitch)
        case .loginShell:
            loginShellRow
        case .share:
            if let hostID {
                Button { flow.openShare(of: hostID) } label: {
                    HostRowLabel(title: "Share…")
                }
                .listAction()
                .accessibilityIdentifier("hosts.share")
            }
        case .hostService:
            if let hostID, let service = statusCache.models(for: hostID, hosts: hosts)?.hostService {
                HostServiceRow(hostID: hostID, model: service)
            }
        case .nameAndAppearance:
            if let hostID { HostIdentitySection(overview: overview, hostID: hostID) }
        }
    }

    @ViewBuilder
    private var loginShellRow: some View {
        if case .offline = overview.status {
            HostRowLabel(title: "Login Shell", subtitle: "Available once connected")
                .foregroundStyle(.secondaryText)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("hosts.tool.loginShell.unavailable")
        } else if isReadOnly {
            // 唯讀裝置進不了登入 Shell(#1110):入口留著,用白話說明為什麼不能點。
            HostRowLabel(title: "Login Shell", subtitle: "This device can only look, so it can’t open a terminal on this host.")
                .foregroundStyle(.secondaryText)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("hosts.tool.loginShell.readOnly")
        } else {
            // 全螢幕開啟,不是 push(#1266)。
            Button { flow.openLoginShell(overview.host) } label: {
                HostRowLabel(title: "Login Shell")
            }
            .listAction()
            .accessibilityIdentifier("hosts.tool.loginShell")
        }
    }

    // MARK: - 移除主機

    private func removeSection(_ hostID: UUID) -> some View {
        Section {
            Button("Remove Host", role: .destructive) { flow.requestDeletion(of: hostID, name: overview.name) }
                .destructiveListAction()
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("hosts.delete")
                .confirmationDialog(
                    Text("Remove “\(flow.pendingDeletion?.name ?? "")” from This Device?"),
                    isPresented: Binding { flow.pendingDeletion != nil } set: { if !$0 { flow.cancelDeletion() } },
                    titleVisibility: .visible, presenting: flow.pendingDeletion
                ) { request in
                    Button("Remove Host", systemImage: "trash", role: .destructive) { confirmRemoval(request, false) }
                        .accessibilityIdentifier("hosts.delete.confirm")
                    // 系統確認對話框放不進勾選框:兩顆按鈕,預設(第一顆)不動主機(#885)。
                    if hosts.offersHostServiceRemoval(for: request.id) {
                        Button("Remove Host and Host Service", role: .destructive) { confirmRemoval(request, true) }
                            .accessibilityIdentifier("hosts.delete.confirmWithService")
                    }
                    Button("Cancel", role: .cancel) { flow.cancelDeletion() }
                } message: { request in
                    if hosts.offersHostServiceRemoval(for: request.id) {
                        // 連不上主機時主機服務會留著:刪除前先說明,刪除後頁面已離開、提示看不到(#885)。
                        Text("This only removes the host from Purrdr. The host itself and the agents on it aren’t affected. Anything Purrdr added for this device on the host is put back.\nChoose “Remove Host and Host Service” to also remove the host service from the host. If the host can’t be reached, the host service stays on it.")
                    } else {
                        Text("This only removes the host from Purrdr. The host itself and the agents on it aren’t affected. Anything Purrdr added for this device on the host is put back.")
                    }
                }
        }
    }

    // MARK: - 動作

    private func retry() {
        hosts.agentList.list(for: overview.host)?.retry()
    }

    private func pair() {
        if let hostID { flow.openPairing(of: hostID) }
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
                    .foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.trailing)
            } label: {
                Text(title)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote) // help:exempt 列的資料副標,非說明
                        .foregroundStyle(.secondaryText)
                }
            }
            // 列高交給 List 的標準列高(再疊 minHeight 44 會讓主機 tab 的列比設定 tab 高約 22pt,設計稿 Host 是標準列高)。
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 「ADE」列(#1417):主機上的 ADE 與版本,比照「主機通知」列(左標題、右值),不可點、沒有圖示。
struct HostADERow: View {
    let value: String

    var body: some View {
        HostRowLabel(title: "ADE", detail: Text(verbatim: value))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hosts.ade")
    }
}

/// 連線方式區塊(#1354、#1417):左標題、右側目前使用的方式名稱(沒有圖示),點了進連線方式頁;與「主機通知」列同一個列元件。
struct HostConnectionSection: View {
    let hostID: UUID
    let overview: HostOverview
    let hosts: HostsModel

    var body: some View {
        NavigationLink(value: SettingsRoute.connectionMethods(hostID)) {
            HostRowLabel(title: "Connection Methods", detail: overview.connectionBadge.map { Text(verbatim: $0.text) })
        }
        .accessibilityValue(overview.connectionBadge.map { Text($0.voiceOver) } ?? Text(verbatim: ""))
        .accessibilityIdentifier("hosts.connection")
    }
}

/// 連線狀態列(設計稿 Host):圓點加標題與一行說明,需要處理時下面有動作鈕。
struct HostStatusRow: View {
    let overview: HostOverview
    let retry: () -> Void
    let pair: () -> Void
    let update: () -> Void
    /// 備援中的「切回」(#1271);沒給就不顯示。
    var switchBack: (() -> Void)?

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
                            if let subtitle {
                                subtitle
                                    .font(.footnote) // help:exempt 主機狀態,非說明
                                    .foregroundStyle(.secondaryText)
                            }
                        }
                    }
                    failoverNote
                    action
                    offlineDiagnosis
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hosts.status")
        }
    }

    /// 自動備援的說明(#1271):備援中或已改用某組、被跳過的連線方式;備援中有「切回」。
    @ViewBuilder
    private var failoverNote: some View {
        if let note = overview.failoverNote {
            VStack(alignment: .leading, spacing: 6) {
                switch note.kind {
                case .failedOver:
                    Label("Using backup: \(note.currentName)", systemImage: "arrow.triangle.swap")
                        .font(.footnote.weight(.semibold)) // help:exempt 狀態,非說明
                        .accessibilityIdentifier("hosts.status.failover")
                    Text("\(note.preferredName) couldn’t connect, so Purrdr switched. It stays on this one until you switch back or the connection drops.")
                        .font(.footnote) // help:exempt 狀態,非說明
                        .foregroundStyle(.secondaryText)
                case .manual:
                    Label("Switched to \(note.currentName)", systemImage: "arrow.triangle.swap")
                        .font(.footnote.weight(.semibold)) // help:exempt 狀態,非說明
                        .accessibilityIdentifier("hosts.status.manualSwitch")
                case nil:
                    EmptyView()
                }
                ForEach(note.notices, id: \.self) { notice in
                    Text(notice)
                        .font(.footnote) // help:exempt 狀態,非說明
                        .foregroundStyle(.secondaryText)
                }
                if note.canSwitchBack {
                    Button("Switch Back to \(note.preferredName)") { switchBack?() }
                        .secondaryInlineButton()
                        .accessibilityIdentifier("hosts.status.switchBack")
                }
            }
        }
    }

    /// 連不上時的分段診斷(#890):與新增主機、編輯主機的連線失敗畫面同一個元件;進階資訊預設收起,點開才顯示。
    @ViewBuilder
    private var offlineDiagnosis: some View {
        if let diagnosis = overview.offlineDiagnosis {
            DisclosureGroup {
                ConnectionFailureView(
                    message: DisplayedError(diagnosis.headline, category: "ConnectionDiagnosis", code: diagnosis.failedSegment.map { String(describing: $0.kind) } ?? "unknown"),
                    diagnosis: diagnosis, details: diagnosis.rawReason, area: "HostOverviewView", idPrefix: "hostOverview")
                    .padding(.top, 6)
            } label: {
                Text("Find Out Why")
                    .accessibilityIdentifier("hosts.status.diagnosisToggle")
            }
            .font(.footnote) // help:exempt 診斷動作的標籤,非說明
        }
    }

    // MARK: 標題

    private var indicator: some View {
        HostStatusIndicator(status: overview.status)
    }

    private var title: Text { overview.status.titleText }

    private var subtitle: Text? {
        switch overview.status {
        case .demo: Text("Try Purrdr with sample conversations. Nothing connects to a host.")
        case .connecting, .online: nil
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

    // MARK: 動作

    @ViewBuilder
    private var action: some View {
        switch overview.status {
        case .offline:
            Button("Try Again", action: retry)
                .secondaryInlineButton()
                .accessibilityIdentifier("hosts.status.retry")
        case .needsPairing:
            Button("Enter Pairing Code", action: pair)
                .primaryInlineButton()
                .accessibilityIdentifier("hosts.status.pair")
        case .needsReconfirmation:
            Button("Check Host", action: update)
                .primaryInlineButton()
                .accessibilityIdentifier("hosts.status.reconfirm")
        case .herdrTooOld:
            if overview.connection?.usesHostService == true {
                Text("Update herdr on the host.")
                    .font(.footnote) // help:exempt (c) 使用者要到主機上做的步驟
                    .foregroundStyle(.secondaryText)
            } else {
                Button("Update herdr", action: update)
                    .primaryInlineButton()
                    .accessibilityIdentifier("hosts.status.updateHerdr")
            }
        case .demo, .connecting, .online, .readOnly:
            EmptyView()
        }
    }
}

/// 連線狀態的圓點(線上、讀取中、有問題各一種;狀態用圖示加文字,不只靠顏色)。
struct HostStatusIndicator: View {
    let status: HostOverview.Status

    var body: some View {
        switch status {
        case .online, .readOnly, .demo:
            Circle().fill(StatusTone.accent.style).frame(width: 8, height: 8).accessibilityHidden(true)
        case .connecting:
            ProgressView().controlSize(.small)
        case .offline, .needsPairing, .needsReconfirmation, .herdrTooOld:
            Image(systemName: ErrorLabel.symbolName)
                .font(.caption) // help:exempt 錯誤圖示,非說明
                .foregroundStyle(.red)
                .accessibilityHidden(true)
        }
    }
}

extension HostOverview.Status {
    /// 連線狀態的標題(狀態卡與設定根頁的主機清單共用)。
    var titleText: Text {
        switch self {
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
}

extension HostOverview {
    /// 「ADE」列的值(#1417):herdr 與版本;版本未知就沒有這一列。
    package var herdrLine: String? {
        herdrVersion.map { "herdr \($0)" }
    }

    /// 只在連線中、線上才顯示(連不上時版本可能是舊的,不當成現況)。
    package var adeValue: String? {
        switch status {
        case .connecting, .online, .readOnly: herdrLine
        case .demo, .offline, .needsPairing, .needsReconfirmation, .herdrTooOld: nil
        }
    }
}
