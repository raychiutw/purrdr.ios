import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import PurrdrHTTPS
import SwiftUI

/// 設定 tab 的單台主機詳細頁(#392、#742、#851):一頁長 List,區塊由上到下依常用度
/// (連線狀態、用量、主機通知、Agent、工具、主機服務、主機、移除主機)。順序與出現與否由 `HostHomeLayout` 決定。
/// 主機服務、名稱、外觀、進階都是子頁(#855),沒有展開列。
struct HostOverviewView: View {
    @Environment(\.scenePhase) private var scenePhase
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

    private var isReadOnly: Bool { overview.isReadOnlyDevice }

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
            // 列底色要套在列的容器上(套在 List 上不會傳給列)。
            .listRow()
        }
        .appGroupedList()
        .scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("sheet.hosts")
        .pullToReload {
            // 下拉重新整理即重試(#1492):離線時重新連線。
            if case .offline = overview.status { retry() }
            if let hostID { await statusCache.models(for: hostID, hosts: hosts)?.refresh() }
            await hosts.rereadIfHerdrOutdated(overview)
            await hosts.refreshOverviewFacts(for: overview.host)
            await statusCache.agentSettings(for: overview.host, hosts: hosts)?.load()
            await adeStatus?.refresh()
        }
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await adeStatus?.run() }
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

    /// 有地方可帶才問:SSH 主機到安裝流程,HTTPS 與中繼主機到主機服務頁(A3)。
    private func upgradePromptDestination(for hostID: UUID) -> HostHomeLayout.UpgradePromptDestination? {
        let service = statusCache.models(for: hostID, hosts: hosts)?.hostService
        let hasInstaller = hosts.hosts.first { $0.id == hostID }.flatMap { hosts.hostServiceInstaller(for: $0) } != nil
        return HostHomeLayout.upgradePromptDestination(
            hasInstaller: hasInstaller, updatesInApp: service?.canUpdate == true,
            hasUpdateInstructions: service.flatMap { hosts.hostServiceUpdateInstructions(for: hostID, content: $0.content) } != nil)
    }

    /// 既有使用者的舊主機:第一次看到太舊時自動開更新頁,之後只能從「安裝或更新主機服務」自己再開(#779)。
    private func promptHostServiceUpgradeOnce(needsUpgrade: Bool) {
        guard let hostID, needsUpgrade, hosts.shouldAutoPromptHostServiceUpgrade(for: hostID, needsUpgrade: needsUpgrade),
            let destination = upgradePromptDestination(for: hostID)
        else { return }
        hosts.markHostServiceUpgradePrompted(hostID)
        // 分流在 `SettingsFlow.openUpgradePrompt`:SSH 主機開安裝 sheet,HTTPS 與中繼主機到主機服務頁(P12)。
        flow.openUpgradePrompt(destination, hostID: hostID)
    }

    @ViewBuilder
    private func sectionView(_ section: HostHomeSection) -> some View {
        switch section {
        case .status:
            HostStatusRow(overview: overview)
        case .ades:
            ADESection(overview: overview, content: homeContent.ades)
        case .settings:
            settingsSection
        case .agents:
            if let model = statusCache.agentSettings(for: overview.host, hosts: hosts) {
                HostAgentsContent(host: overview.host, model: model, isReadOnly: isReadOnly)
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
            agentSettingsModel: statusCache.agentSettings(for: overview.host, hosts: hosts) != nil,
            ades: adeStatus?.content ?? .unavailable)
    }

    private var adeStatus: ADEStatusModel? { hosts.member(for: overview.host).adeStatusModel() }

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
            if let value = overview.adeValue {
                let needsAction = overview.herdrNeedsUpdate || overview.needsHerdrSetup
                if needsAction || overview.herdrUnreadiness != nil, let hostID {
                    NavigationLink(value: SettingsRoute.herdrUpdate(hostID)) { HostADERow(value: value, needsUpdate: needsAction) }
                        .accessibilityIdentifier("hosts.ade.update")
                } else {
                    HostADERow(value: value)
                }
            }
        case .source(let source):
            AgentSourceRow(host: overview.host, source: source)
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
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("hosts.tool.loginShell.unavailable")
        } else if isReadOnly {
            // 唯讀裝置進不了登入 Shell(#1110):入口留著,用白話說明為什麼不能點。
            HostRowLabel(title: "Login Shell", subtitle: "This device can only look, so it can’t open a terminal on this host.")
                .foregroundStyle(.palette(.inkSecondary))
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
                .hostRemovalConfirmation(
                    request: Binding { flow.pendingDeletion } set: { if $0 == nil { flow.cancelDeletion() } },
                    hosts: hosts, confirm: confirmRemoval)
        }
    }

    // MARK: - 動作

    private func retry() {
        hosts.agentList.list(for: overview.host)?.retry()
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
    private let title: Text
    private let detail: Text?
    private let subtitle: LocalizedStringKey?
    /// 需要處理(#1492):右側說明旁加系統的提示圖示。
    private let attention: Bool

    init(title: LocalizedStringKey, detail: Text? = nil, subtitle: LocalizedStringKey? = nil, attention: Bool = false) {
        self.init(Text(title), detail: detail, subtitle: subtitle, attention: attention)
    }

    /// 主機給的名稱,不翻譯。
    init(verbatim title: String, detail: Text?, attention: Bool) {
        self.init(Text(verbatim: title), detail: detail, subtitle: nil, attention: attention)
    }

    private init(_ title: Text, detail: Text?, subtitle: LocalizedStringKey?, attention: Bool) {
        self.title = title
        self.detail = detail
        self.subtitle = subtitle
        self.attention = attention
    }

    var body: some View {
        // 右側說明用系統的 `LabeledContent`(大字級自動換行);標題下的副標是上下兩行。
        if let detail {
            LabeledContent {
                HStack(spacing: 6) {
                    detail
                        .foregroundStyle(.palette(.inkSecondary))
                        .multilineTextAlignment(.trailing)
                    if attention {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.palette(.statusNeedsYou))
                            .accessibilityLabel("Needs Attention")
                    }
                }
            } label: {
                title
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                title
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote) // help:exempt 列的資料副標,非說明
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            // 列高交給 List 的標準列高(再疊 minHeight 44 會讓主機 tab 的列比設定 tab 高約 22pt,設計稿 Host 是標準列高)。
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 舊版主機服務的「ADE」列(#1417;查得到 `ade.status` 的主機是 `ADESection`):主機上的 ADE 與版本,比照「主機通知」列(左標題、右值),不可點、沒有圖示。
struct HostADERow: View {
    let value: String
    /// herdr 太舊(#1492):列尾加提示標記,點進去更新。
    var needsUpdate = false

    var body: some View {
        HostRowLabel(title: "ADE", detail: Text(verbatim: value), attention: needsUpdate)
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
            HostRowLabel(title: "Connection Methods", detail: overview.connectionBadge.map { Text(verbatim: $0.text) }, attention: overview.connectionNeedsAttention)
        }
        .accessibilityValue(overview.connectionBadge.map { Text($0.voiceOver) } ?? Text(verbatim: ""))
        .accessibilityIdentifier("hosts.connection")
    }
}

/// 連線狀態列(#1492):只有燈號與狀態名稱;補救動作在連線方式頁與「ADE」列。
struct HostStatusRow: View {
    let overview: HostOverview

    private var presentation: HostStatusPresentation { HostStatusPresentation(overview) }

    var body: some View {
        Section {
            Group {
                if overview.showsSkeleton {
                    // 第一次連線、還沒有任何內容:同形狀的狀態骨架(#496);重連時保留最後已知的內容。
                    SkeletonBlock(height: 18).containerRelativeFrame(.horizontal) { width, _ in width * 0.3 }
                        .skeleton(identifier: "hosts.status.skeleton")
                } else {
                    HStack(spacing: 10) {
                        HostStatusIndicator(overview: overview)
                        Text(verbatim: presentation.title)
                            .font(.headline)
                    }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hosts.status")
        }
    }
}

/// 連線狀態的圓點(線上、讀取中、有問題各一種;狀態用圖示加文字,不只靠顏色)。
struct HostStatusIndicator: View {
    let overview: HostOverview

    var body: some View {
        switch HostStatusPresentation(overview).indicator {
        case .accent:
            Circle().fill(StatusTone.accent.style).frame(width: 8, height: 8).accessibilityHidden(true)
        case .progress:
            ProgressView().controlSize(.small)
        case .problem:
            Image(systemName: ErrorLabel.symbolName)
                .font(.caption) // help:exempt 錯誤圖示,非說明
                .foregroundStyle(.palette(.destructive))
                .accessibilityHidden(true)
        case .todo:
            // 待辦與「ADE」列同一個橘色提示(#1580)。
            Image(systemName: "exclamationmark.circle.fill")
                .font(.caption) // help:exempt 待辦圖示,非說明
                .foregroundStyle(.palette(.statusNeedsYou))
                .accessibilityHidden(true)
        }
    }
}

extension HostOverview {
    /// 連線狀態的標題(狀態區塊與設定根頁的主機清單共用,含「線上 · 備援中」)。
    var titleText: Text { Text(verbatim: HostStatusPresentation(self).title) }
}

extension HostOverview {
    /// 「ADE」列的值(#1417):herdr 與版本;版本未知就沒有這一列。
    package var herdrLine: String? {
        herdrVersion.map { "herdr \($0)" }
    }

    /// 只在連線中、線上才顯示(連不上時版本可能是舊的,不當成現況)。
    package var adeValue: String? {
        if let herdrUnreadiness, sourcesAreCurrent { return herdrUnreadiness.shortTitle }
        return switch status {
        case .connecting, .online, .readOnly: herdrLine
        case .herdrTooOld(let version): herdrLine ?? "herdr \(version)"
        case .herdrNotReady(let reason): reason.shortTitle
        case .demo, .offline, .needsPairing, .needsReconfirmation: nil
        }
    }
}
