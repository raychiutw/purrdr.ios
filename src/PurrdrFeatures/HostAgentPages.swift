import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機頁通知列尾的狀態(#1266):通知只從主機頁進,列尾直接看得到開或關。
enum HostNotificationsStatus: Equatable {
    case signInRequired, on, off

    /// 沒登入帳號是需要登入;開著是開;其餘(關、還沒讀到)是關。
    static func resolve(isOn: Bool?, needsSignIn: Bool) -> HostNotificationsStatus {
        if needsSignIn { return .signInRequired }
        return isOn == true ? .on : .off
    }

    var text: Text {
        switch self {
        case .signInRequired: Text("Sign-In Required")
        case .on: Text("On")
        case .off: Text("Off")
        }
    }
}

/// 主機頁上的「通知」導覽列(#854、#1266):進通知子頁,列尾顯示開或關。
struct HostNotificationsRow: View {
    let host: HostSelection
    let status: HostNotificationsStatus

    var body: some View {
        Section {
            NavigationLink(value: SettingsRoute.notifications(host)) {
                HostRowLabel(title: "Host Notifications", detail: status.text)
            }
            .accessibilityIdentifier("hosts.notifications")
        }
    }
}

/// 主機頁上的「Agent」導覽列(#854);右側顯示啟用中的 Agent 名稱。
struct HostAgentsRow: View {
    let host: HostSelection
    let model: HostAgentSettingsModel

    var body: some View {
        Section {
            NavigationLink(value: SettingsRoute.agents(host)) {
                HostRowLabel(title: "Agent", detail: enabledNames.map { Text(verbatim: $0) })
            }
            .accessibilityIdentifier("hosts.agents")
        }
    }

    private var enabledNames: String? {
        let names = model.enabledNames
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}

/// 通知子頁(#854):開關、通知種類勾選列、傳送測試通知。
struct HostNotificationsPage: View {
    let hosts: HostsModel
    let host: HostSelection
    let member: MemberModel
    let openAccount: () -> Void
    let pair: (UUID) -> Void

    var body: some View {
        List {
            Group {
                HostNotificationsSection(hosts: hosts, host: host, phase: member.phase, openAccount: openAccount, pair: pair)
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .hostPushConfirmation(hosts.hostPushes.first { $0.host == host }.map { [$0] } ?? [])
        .accessibilityIdentifier("hosts.notifications.page")
    }
}

/// Agent 頁(#854、#1148、#1265):每種 Agent 一列(啟用開關加一句狀態),就地展開依序是「常用」「用量讀取」「進階」,
/// 不再推第 4 層詳細頁(設定最多 3 層)。展開用系統 `DisclosureGroup`;編排規則在 `AgentExpansionPlan`。
/// 開著的才顯示用量、才能在這台主機新增聊天;需要設定的 Agent 預設展開。
struct HostAgentsPage: View {
    let host: HostSelection
    let model: HostAgentSettingsModel
    let integration: AgentIntegrationModel?
    let statusModels: HostStatusModels?
    let settings: HostSettings?
    let isReadOnly: Bool

    @Environment(\.usageSections) private var usageSections
    /// 使用者點過的展開狀態;沒點過的依「需要設定」決定預設。
    @State private var userExpanded: [AgentID: Bool] = [:]
    @State private var advancedOpen: Set<AgentID> = []
    /// Antigravity 的用量讀取 model(讀用量的同意與還原;開關只在展開內,同意 sheet 掛在整頁)。
    @State private var antigravityUsage: PlanUsageModel?

    var body: some View {
        List {
            Group {
                ForEach(model.rows) { row in
                    Section {
                        header(row)
                        if !plan(for: row).isEmpty {
                            DisclosureGroup(isExpanded: expansion(for: row)) {
                                expandedContent(row)
                            } label: {
                                // 帶 Agent 名,VoiceOver 才分得出是哪一種 Agent 的展開。
                                Text("\(row.name) Settings")
                                    .accessibilityIdentifier("hosts.agents.row.\(row.agent.canonicalName)")
                                    // 展開狀態寫成 value:UI 測試靠它決定要不要點(系統沒有公開)。
                                    .accessibilityValue(Text(verbatim: expansion(for: row).wrappedValue ? "expanded" : "collapsed"))
                            }
                        }
                    }
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .task {
            await model.load()
            await integration?.refreshIfNeeded()
            // 從通知或深層連結直接進來時主機首頁沒讀過,這裡補讀一次(讀過就不重讀)。
            await statusModels?.settings.loadIfNeeded()
            if antigravityUsage == nil, model.rows.contains(where: { $0.agent == .agy }) {
                antigravityUsage = usageSections?.planUsage(host, .agy)
            }
        }
        // Agent 整合的同意畫面(#828):每台主機同意一次;對話框掛在觸發安裝的這一頁。
        .agentIntegrationConsent(integration)
        // 寫入主機設定的同意 sheet 掛在整頁,不掛在 List 的列上(#1262);
        // 放在 background 的獨立節點:同一個畫面上疊兩個 sheet 修飾詞,SwiftUI 只呈現其中一個。
        .background {
            Color.clear.modifier(AgentHookConsents(statusModels: statusModels, launcher: settings?.codexLauncher, usage: antigravityUsage))
        }
        .accessibilityIdentifier("hosts.agents.page")
    }

    // MARK: 列(啟用開關與一句狀態)

    /// 啟用開關加一句狀態(整列是 Toggle,辨識碼 `hosts.agents.<名稱>`);展開在下一列的系統 DisclosureGroup。
    private func header(_ row: HostAgentSettingsModel.Row) -> some View {
        let key = row.agent.canonicalName
        return Toggle(isOn: Binding(get: { row.isEnabled }, set: { model.setEnabled(row.agent, $0) })) {
            HStack(spacing: 12) {
                AgentKindAvatar(kind: AgentID(herdrName: key))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.name)
                    status(for: row)
                }
            }
        }
        .accessibilityIdentifier("hosts.agents.\(key)")
    }

    /// 列的一句狀態:需要設定(橙)、沒偵測到、已停用(次要色);都不是且偵測到就說在主機上找到了。
    @ViewBuilder
    private func status(for row: HostAgentSettingsModel.Row) -> some View {
        let id = "hosts.agents.status.\(row.agent.canonicalName)"
        switch AgentSetupPresentation.badge(row, status: integration?.status(for: row.agent)) {
        case .needsSetup:
            Label("Needs Setup", systemImage: "exclamationmark.circle")
                .font(.footnote) // help:exempt 列的狀態,非說明
                .foregroundStyle(.orange)
                .accessibilityIdentifier("\(id).needsSetup")
        case .notDetected:
            Label("Not found", systemImage: "questionmark.circle")
                .font(.footnote) // help:exempt 列的狀態,非說明
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("\(id).notDetected")
        case .turnedOff:
            Label("Off", systemImage: "circle.slash")
                .font(.footnote) // help:exempt 列的狀態,非說明
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("\(id).off")
        case nil:
            if row.detection == .detected {
                Text("Found on this host")
                    .font(.footnote) // help:exempt 列的狀態,非說明
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("\(id).found")
            }
        }
    }

    // MARK: 展開內容

    private func expansion(for row: HostAgentSettingsModel.Row) -> Binding<Bool> {
        Binding(
            get: { userExpanded[row.agent] ?? defaultExpanded(row) },
            set: { userExpanded[row.agent] = $0 })
    }

    /// 沒點過時,需要設定(或安裝中、剛裝好要重開)就預設展開。
    private func defaultExpanded(_ row: HostAgentSettingsModel.Row) -> Bool {
        guard let integration else { return false }
        return AgentSetupPresentation.needsSetup(row, status: integration.status(for: row.agent)) || showsIntegration(row, integration)
    }

    /// 整合列的出現條件(同改版前):已啟用、偵測到、狀態不是最新或讀不到。
    private func showsIntegration(_ row: HostAgentSettingsModel.Row, _ integration: AgentIntegrationModel) -> Bool {
        row.isEnabled && row.detection == .detected && integration.status(for: row.agent) != .fine
            && integration.status(for: row.agent) != .unknown
    }

    private func plan(for row: HostAgentSettingsModel.Row) -> AgentExpansionPlan {
        .make(
            agent: row.agent, isEnabled: row.isEnabled, detectionMissing: row.detection == .notDetected,
            showsIntegration: integration.map { showsIntegration(row, $0) } ?? false, isReadOnly: isReadOnly)
    }

    @ViewBuilder
    private func expandedContent(_ row: HostAgentSettingsModel.Row) -> some View {
        let plan = plan(for: row)
        let key = row.agent.canonicalName
        ForEach(plan.groups, id: \.self) { group in
            switch group {
            case .common:
                groupHeader("Common", id: "hosts.agents.\(key).group.common")
                ForEach(plan.common, id: \.self) { item in
                    itemView(item, row: row)
                }
                if plan.needsEnable {
                    Text("Turn this Agent on to change its settings.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hosts.agents.\(key).needsEnable")
                }
            case .usageReading:
                groupHeader("Usage Reading", id: "hosts.agents.\(key).group.usage")
                AgentUsageReadingRows(
                    agent: row.agent, kind: plan.usageReading, isDisabled: plan.usageIsDisabled,
                    model: row.agent == .agy ? antigravityUsage : nil)
            case .advanced:
                DisclosureGroup(isExpanded: advancedBinding(row.agent)) {
                    ForEach(plan.advanced, id: \.self) { item in
                        itemView(item, row: row)
                    }
                } label: {
                    Text("Advanced")
                        .accessibilityIdentifier("hosts.agents.\(key).advanced")
                }
            }
        }
        if plan.readOnlyNote {
            Text("Read-only devices can’t change this")
                .font(.footnote) // help:exempt 唯讀裝置的停用原因
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hosts.agents.\(key).readOnly")
        }
    }

    private func advancedBinding(_ agent: AgentID) -> Binding<Bool> {
        Binding(
            get: { advancedOpen.contains(agent) },
            set: { if $0 { advancedOpen.insert(agent) } else { advancedOpen.remove(agent) } })
    }

    private func groupHeader(_ title: LocalizedStringKey, id: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold)) // help:exempt 展開裡的組別標題
            .foregroundStyle(.secondaryText)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func itemView(_ item: AgentExpansionPlan.Item, row: HostAgentSettingsModel.Row) -> some View {
        switch item {
        case .detection:
            if let detection = detectionText(row.detection) {
                detection
                    .font(.footnote) // help:exempt 偵測狀態,非說明
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hosts.agents.\(row.agent.canonicalName).detection")
            }
        case .integration:
            if let integration {
                AgentIntegrationRow(
                    agentName: row.name, status: integration.status(for: row.agent),
                    canInstall: integration.canInstall && !isReadOnly,
                    install: { Task { await integration.requestInstall(row.agent) } }, agent: row.agent)
            }
        case .claudeHook:
            if let hooks = statusModels?.claudeHooks { ClaudeHooksSection(model: hooks) }
        case .antigravityHook:
            if let hooks = statusModels?.antigravityHooks { AntigravityHooksSection(model: hooks) }
        case .codexTitle:
            if let title = statusModels?.codexTitle { CodexPaneTitleSection(model: title) }
        case .codexLauncher:
            if let launcher = settings?.codexLauncher { CodexLauncherRows(model: launcher, isReadOnly: isReadOnly) }
        }
    }

    private func detectionText(_ detection: HostAgentSettingsModel.Detection) -> Text? {
        switch detection {
        case .detected: Text("Found on this host")
        case .notDetected: Text("Not found")
        case .checking, .unknown: nil
        }
    }
}

/// 各種 hook 與設定的同意 sheet(統一的「寫入主機設定」);一次只會有一個 model 在等同意,
/// 所以只掛一個 sheet(多個 sheet 修飾詞疊在同一個畫面上時,SwiftUI 只呈現其中一個)。
/// 用 `sheet(item:)`:收起的動畫期間 SwiftUI 保留最後的項目,內容不會閃成空白。
private struct AgentHookConsents: ViewModifier {
    let statusModels: HostStatusModels?
    let launcher: CodexLauncherModel?
    let usage: PlanUsageModel?

    private enum Pending: String, Identifiable {
        case claude, antigravity, codexTitle, codexLauncher, antigravityUsage
        var id: String { rawValue }
    }

    private var pending: Pending? {
        if statusModels?.claudeHooks?.isConfirmingInstall == true { return .claude }
        if statusModels?.antigravityHooks?.isConfirmingInstall == true { return .antigravity }
        if statusModels?.codexTitle?.isConfirmingInstall == true { return .codexTitle }
        if launcher?.isConfirmingInstall == true { return .codexLauncher }
        if let usage, case .confirming = usage.state { return .antigravityUsage }
        return nil
    }

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { pending }, set: { if $0 == nil { cancelPending() } })) { item in
            switch item {
            case .claude:
                WriteHostConsentSheet(
                    consent: .claudeHook, idPrefix: "hostStatus.claudeHook.consent",
                    agree: { statusModels?.claudeHooks?.acceptInstall() }, cancel: { statusModels?.claudeHooks?.cancelConfirmation() })
            case .antigravity:
                WriteHostConsentSheet(
                    consent: .antigravityApproval, idPrefix: "hostStatus.antigravityHook.consent",
                    agree: { statusModels?.antigravityHooks?.acceptInstall() }, cancel: { statusModels?.antigravityHooks?.cancelConfirmation() })
            case .codexTitle:
                WriteHostConsentSheet(
                    consent: .codexPaneTitle, idPrefix: "hostStatus.codexTitle.consent",
                    agree: { statusModels?.codexTitle?.acceptInstall() }, cancel: { statusModels?.codexTitle?.cancelConfirmation() })
            case .codexLauncher:
                WriteHostConsentSheet(
                    consent: .codexLauncher, idPrefix: "settings.codexLauncher.consent",
                    agree: { launcher?.acceptInstall() }, cancel: { launcher?.cancelConsent() })
            case .antigravityUsage:
                WriteHostConsentSheet(
                    consent: .antigravityUsage, idPrefix: "hosts.agents.agy.usage.consent",
                    agree: { usage?.acceptConsent() }, cancel: { usage?.cancelConsent() })
            }
        }
    }

    private func cancelPending() {
        switch pending {
        case .claude: statusModels?.claudeHooks?.cancelConfirmation()
        case .antigravity: statusModels?.antigravityHooks?.cancelConfirmation()
        case .codexTitle: statusModels?.codexTitle?.cancelConfirmation()
        case .codexLauncher: launcher?.cancelConsent()
        case .antigravityUsage: usage?.cancelConsent()
        case nil: break
        }
    }
}
