import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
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
        NavigationLink(value: SettingsRoute.notifications(host)) {
            HostRowLabel(title: "Host Notifications", detail: status.text)
        }
        .accessibilityIdentifier("hosts.notifications")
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
        let section = HostNotificationsSection(hosts: hosts, host: host, phase: member.phase, openAccount: openAccount, pair: pair)
        List {
            Group { section }
                .listRow()
        }
        .appGroupedList()
        .pullToReload { await section.load() }
        .hostPushConfirmation(hosts.hostPushes.first { $0.host == host }.map { [$0] } ?? [])
        .accessibilityIdentifier("hosts.notifications.page")
    }
}

/// 主機詳細頁上的 Agent 區(#854、#1417、#1486):每種 Agent 一列——頭像、名稱、一句狀態、啟用開關,沒有子開關、小標題、同意畫面與確認對話框。
/// 啟用 Agent 就是同意(ADR-0002、ADR-0020 補遺):開關送主機的啟用或停用,畫面用主機回的狀態。
/// 開著的才顯示用量、才能在這台主機新增聊天。一句狀態的規則在 `AgentRowStatus`;只在狀況出現時才有的說明(失敗、鎖住、唯讀)保留。
struct HostAgentsContent: View {
    let host: HostSelection
    let model: HostAgentSettingsModel
    let isReadOnly: Bool

    static let scrollAnchor = "hosts.agents.section"

    var body: some View {
        Section {
            ForEach(model.rows) { row in
                header(row)
                if model.statusLine(for: row.agent).offersRetry {
                    recovery(row)
                }
            }
            if isReadOnly {
                Text("This device can’t change the host. These switches only affect this phone.")
                    .font(.footnote) // help:exempt 唯讀裝置的停用原因
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("hosts.agents.readOnly")
            }
        }
        .id(Self.scrollAnchor)
        .task { await model.load() }
    }

    /// 啟用開關,名稱下方是一句狀態;整列是 Toggle,辨識碼 `hosts.agents.<名稱>`。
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

    @ViewBuilder
    private func status(for row: HostAgentSettingsModel.Row) -> some View {
        let key = row.agent.canonicalName
        let id = "hosts.agents.status.\(key)"
        switch model.statusLine(for: row.agent) {
        case .updateHostService:
            warning("Update the host service to set this up", id: "\(id).updateHostService")
        case .requestFailed:
            warning("Couldn’t reach the host", id: "\(id).requestFailed")
        case .setupFailed:
            warning("Setup didn’t finish", id: "\(id).setupFailed")
        case .locked:
            warning(Self.lockedText(model.lockedReason(for: row.agent)), id: "\(id).locked")
        case .restartAgent:
            plain("Close \(row.name) on the host and open it again", id: "\(id).restart")
        case .otherDevices(let count):
            plain("\(count) other devices also use this", id: "\(id).otherDevices")
        case .detected:
            plain("Found on this host", id: "\(id).found")
        case .notFound:
            plain("Not found", id: "\(id).notFound")
        case .none:
            EmptyView()
        }
    }

    /// 被鎖住時每個原因碼一句白話下一步(purrdr.host#393);認不得的原因碼用通用說明。
    static func lockedText(_ reason: AgentActivationReason?) -> LocalizedStringKey {
        switch reason {
        case .claudeSettingsLocked: "Claude Code on the host is set to block this. Change that setting, then switch this on again"
        case .claudeSettingsUnreadable: "Claude Code’s settings on the host can’t be read. Fix or delete that file, then switch this on again"
        case .codexConfigUnreadable: "Codex’s settings on the host can’t be read. Fix or delete that file, then switch this on again"
        case .codexConfigReadOnly: "Codex’s settings on the host can’t be changed. Make that file editable, then switch this on again"
        case .antigravityApprovalUnreadable: "Antigravity’s approval settings on the host can’t be read. Fix or delete that file, then switch this on again"
        case .antigravityApprovalReadOnly: "Antigravity’s approval settings on the host can’t be changed. Make that file editable, then switch this on again"
        case .antigravityUsageUnreadable: "Antigravity’s usage settings on the host can’t be read. Fix or delete that file, then switch this on again"
        case .antigravityUsageReadOnly: "Antigravity’s usage settings on the host can’t be changed. Make that file editable, then switch this on again"
        case .failed, .unrecognized, nil: "Blocked by a setting on the host"
        }
    }

    private func plain(_ text: LocalizedStringKey, id: String) -> some View {
        Text(text)
            .font(.footnote) // help:exempt 列的狀態,非說明
            .foregroundStyle(.palette(.inkSecondary))
            .accessibilityIdentifier(id)
    }

    private func warning(_ text: LocalizedStringKey, id: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote) // help:exempt 列的狀態,非說明
            .foregroundStyle(.palette(.statusNeedsYou))
            .keepsIconColor()
            .accessibilityIdentifier(id)
    }

    /// 失敗時才有:「再試一次」(再送一次啟用)與可拷貝到主機的指令。
    @ViewBuilder
    private func recovery(_ row: HostAgentSettingsModel.Row) -> some View {
        let key = row.agent.canonicalName
        if !isReadOnly {
            Button("Try Again") { model.retry(row.agent) }
                .listAction()
                .accessibilityIdentifier("hosts.agents.\(key).retry")
        }
        if model.statusLine(for: row.agent).showsManualCommand, model.failedIntegration(for: row.agent) {
            AgentIntegrationManualCommand(command: AgentIntegrationCatalog.manualCommand(for: row.agent), idPrefix: "hosts.agents.\(key).integration")
        }
    }
}
