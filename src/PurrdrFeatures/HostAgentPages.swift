import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機頁上的「通知」導覽列(#854):進通知子頁,列上不放開關。
struct HostNotificationsRow: View {
    let host: HostSelection

    var body: some View {
        Section {
            NavigationLink(value: SettingsRoute.notifications(host)) {
                HostRowLabel(title: "Notifications")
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

/// Agent 列表子頁(#854):這台主機的每種 Agent,點一種再進一層。開著的才顯示用量、才能在這台主機新增聊天。
struct HostAgentsPage: View {
    let host: HostSelection
    let model: HostAgentSettingsModel
    let integration: AgentIntegrationModel?

    var body: some View {
        List {
            Group {
                Section {
                    ForEach(model.rows) { row in
                        NavigationLink(value: SettingsRoute.agent(host, row.agent)) {
                            HStack(spacing: 12) {
                                AgentKindAvatar(kind: AgentID(herdrName: row.agent.canonicalName))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: row.name)
                                    (row.isEnabled ? Text("On") : Text("Off"))
                                        .font(.footnote)
                                        .foregroundStyle(.secondaryText)
                                }
                            }
                        }
                        .accessibilityIdentifier("hosts.agents.row.\(row.agent.canonicalName)")
                    }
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
}

/// 某種 Agent 的詳細頁(#854,第 4 層):啟用開關、偵測結果、整合狀態;Claude Code 另有 Hook 與手機核准(ADR-0020),Antigravity 另有手機核准(#970)。
struct HostAgentDetailPage: View {
    let agent: AgentID
    let model: HostAgentSettingsModel
    let integration: AgentIntegrationModel?
    let claudeHooks: ClaudeHooksSettingsModel?
    let antigravityHooks: AntigravityHooksSettingsModel?
    let codexTitle: CodexPaneTitleSettingsModel?
    let isReadOnly: Bool

    var body: some View {
        List {
            Group {
                if let row = model.row(for: agent) {
                    Section {
                        Toggle(isOn: Binding(get: { row.isEnabled }, set: { model.setEnabled(agent, $0) })) {
                            HStack(spacing: 12) {
                                AgentKindAvatar(kind: AgentID(herdrName: agent.canonicalName))
                                    .accessibilityHidden(true)
                                Text(verbatim: row.name)
                            }
                        }
                        .accessibilityIdentifier("hosts.agents.\(agent.canonicalName)")
                        if let detection = detectionText(row.detection) {
                            detection
                                .font(.footnote)
                                .foregroundStyle(.secondaryText)
                                .accessibilityIdentifier("hosts.agents.\(agent.canonicalName).detection")
                        }
                        if let integration, row.isEnabled, row.detection == .detected, integration.status(for: agent) != .fine,
                            integration.status(for: agent) != .unknown
                        {
                            AgentIntegrationRow(
                                agentName: row.name, status: integration.status(for: agent),
                                canInstall: integration.canInstall && !isReadOnly,
                                install: { Task { await integration.requestInstall(agent) } }, agent: agent)
                        }
                    }
                }
                if agent == .claude, let claudeHooks {
                    ClaudeHooksSection(model: claudeHooks)
                }
                if agent == .agy, let antigravityHooks {
                    AntigravityHooksSection(model: antigravityHooks)
                }
                if agent == .codex, let codexTitle {
                    CodexPaneTitleSection(model: codexTitle)
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .task {
            await model.load()
            await integration?.refreshIfNeeded()
            // 從通知或深層連結直接進來時主機首頁沒讀過,這裡補讀一次(讀過就不重讀)。
            if let claudeHooks, claudeHooks.needsLoad { await claudeHooks.refresh() }
            if let antigravityHooks, antigravityHooks.needsLoad { await antigravityHooks.refresh() }
            if let codexTitle, codexTitle.needsLoad { await codexTitle.refresh() }
        }
        // Agent 整合的同意畫面(#828):每台主機同意一次;對話框掛在觸發安裝的這一頁。
        .agentIntegrationConsent(integration)
        .accessibilityIdentifier("hosts.agents.detail")
    }

    private func detectionText(_ detection: HostAgentSettingsModel.Detection) -> Text? {
        switch detection {
        case .detected: Text("Found on this host")
        case .notDetected: Text("Not found")
        case .checking, .unknown: nil
        }
    }
}
