import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機頁上的「通知」導覽列(#854):進通知子頁,列上不放開關。
struct HostNotificationsRow: View {
    let host: HostSelection

    var body: some View {
        Section {
            NavigationLink(value: SettingsRoute.notifications(host)) {
                HostRowLabel(title: "Host Notifications")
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

/// Agent 列表子頁(#854、#1148):每種 Agent 一組——啟用開關在最上層(列上 switch),
/// 下一列進詳細頁,需要設定時直接標「Needs Setup」(讀這台主機的整合狀態)。開著的才顯示用量、才能在這台主機新增聊天。
struct HostAgentsPage: View {
    let host: HostSelection
    let model: HostAgentSettingsModel
    let integration: AgentIntegrationModel?

    var body: some View {
        List {
            Group {
                ForEach(model.rows) { row in
                    Section {
                        Toggle(isOn: Binding(get: { row.isEnabled }, set: { model.setEnabled(row.agent, $0) })) {
                            HStack(spacing: 12) {
                                AgentKindAvatar(kind: AgentID(herdrName: row.agent.canonicalName))
                                    .accessibilityHidden(true)
                                Text(verbatim: row.name)
                            }
                        }
                        .accessibilityIdentifier("hosts.agents.\(row.agent.canonicalName)")
                        NavigationLink(value: SettingsRoute.agent(host, row.agent)) {
                            if needsSetup(row) {
                                Label("Needs Setup", systemImage: "exclamationmark.circle")
                                    .foregroundStyle(.orange)
                                    .accessibilityIdentifier("hosts.agents.row.\(row.agent.canonicalName).needsSetup")
                            } else {
                                Text("Details")
                            }
                        }
                        .accessibilityIdentifier("hosts.agents.row.\(row.agent.canonicalName)")
                    }
                }
                Section {
                } footer: {
                    Text("Turned-on Agents show their usage and can start new chats on this host. When you add a host, Purrdr finds the Agents on it. You can also turn on one it didn’t find.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .task {
            await model.load()
            await integration?.refreshIfNeeded()
        }
        .accessibilityIdentifier("hosts.agents.page")
    }

    private func needsSetup(_ row: HostAgentSettingsModel.Row) -> Bool {
        guard let integration else { return false }
        return AgentSetupPresentation.needsSetup(row, status: integration.status(for: row.agent))
    }
}

/// 某種 Agent 的詳細頁(#854,第 4 層;#1148):上面是偵測結果,整合與 Hook(ADR-0020:Claude Code 的 Hook、
/// Antigravity 的手機核准、Codex 標題設定)收在預設收起的「Advanced」裡;需要設定時預設展開。
/// 啟用開關在上一層的列表頁,這裡不重複。
struct HostAgentDetailPage: View {
    let agent: AgentID
    let model: HostAgentSettingsModel
    let integration: AgentIntegrationModel?
    let statusModels: HostStatusModels?
    let isReadOnly: Bool

    @State private var advancedExpanded: Bool?

    var body: some View {
        List {
            Group {
                if let row = model.row(for: agent) {
                    Section {
                        HStack(spacing: 12) {
                            AgentKindAvatar(kind: AgentID(herdrName: agent.canonicalName))
                                .accessibilityHidden(true)
                            Text(verbatim: row.name)
                        }
                        if let detection = detectionText(row.detection) {
                            detection
                                .font(.footnote)
                                .foregroundStyle(.secondaryText)
                                .accessibilityIdentifier("hosts.agents.\(agent.canonicalName).detection")
                        }
                    }
                    Section {
                        Button {
                            advancedExpanded = !isExpanded(row)
                        } label: {
                            HStack {
                                Text("Advanced")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .rotationEffect(.degrees(isExpanded(row) ? 90 : 0))
                                    .foregroundStyle(.secondaryText)
                                    .accessibilityHidden(true)
                            }
                        }
                        .listAction()
                        .accessibilityValue(isExpanded(row) ? Text("Expanded") : Text("Collapsed"))
                        .accessibilityIdentifier("hosts.agents.advanced")
                    }
                    if isExpanded(row) {
                        if let integration, showsIntegration(row, integration) {
                            Section {
                                AgentIntegrationRow(
                                    agentName: row.name, status: integration.status(for: agent),
                                    canInstall: integration.canInstall && !isReadOnly,
                                    install: { Task { await integration.requestInstall(agent) } }, agent: agent)
                            }
                        }
                        if agent == .claude, let claudeHooks = statusModels?.claudeHooks {
                            ClaudeHooksSection(model: claudeHooks)
                        }
                        if agent == .agy, let antigravityHooks = statusModels?.antigravityHooks {
                            AntigravityHooksSection(model: antigravityHooks)
                        }
                        if agent == .codex, let codexTitle = statusModels?.codexTitle {
                            CodexPaneTitleSection(model: codexTitle)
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
        }
        // Agent 整合的同意畫面(#828):每台主機同意一次;對話框掛在觸發安裝的這一頁。
        .agentIntegrationConsent(integration)
        .accessibilityIdentifier("hosts.agents.detail")
    }

    /// 使用者點過就照使用者的;沒點過時,需要設定(或安裝中、剛裝好要重開)就預設展開。
    private func isExpanded(_ row: HostAgentSettingsModel.Row) -> Bool {
        if let advancedExpanded { return advancedExpanded }
        guard let integration else { return false }
        return AgentSetupPresentation.needsSetup(row, status: integration.status(for: agent)) || showsIntegration(row, integration)
    }

    /// 整合列的出現條件(同改版前):已啟用、偵測到、狀態不是最新或讀不到。
    private func showsIntegration(_ row: HostAgentSettingsModel.Row, _ integration: AgentIntegrationModel) -> Bool {
        row.isEnabled && row.detection == .detected && integration.status(for: agent) != .fine
            && integration.status(for: agent) != .unknown
    }

    private func detectionText(_ detection: HostAgentSettingsModel.Detection) -> Text? {
        switch detection {
        case .detected: Text("Found on this host")
        case .notDetected: Text("Not found")
        case .checking, .unknown: nil
        }
    }
}
