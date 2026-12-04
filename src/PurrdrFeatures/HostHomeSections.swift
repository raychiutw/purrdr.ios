import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機首頁(#742,方案 B「攤平首頁」)各區塊的畫面。區塊順序與出現與否由 `HostHomeLayout` 決定,
/// 這裡只畫一個區塊;常用的開關(通知、Agent、主機同步)直接在首頁,低頻的收進系統的展開列(DisclosureGroup)。

// MARK: - 需要登入帳號

/// 「需要登入帳號」提示列:標題、一句說明與直接開帳號登入頁的鈕(登入後關掉帳號頁就回到這一頁)。
struct HostSignInPrompt: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let identifier: String
    let signIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HostRowLabel(title: title, subtitle: message)
            Button("Sign In", action: signIn)
                .listAction()
                .accessibilityIdentifier(identifier)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier).prompt")
    }
}

// MARK: - 主機通知

/// 主機通知區:這台主機的通知開關、要收的種類(展開)與測試通知。通知只在這裡設定(帳號與設定裡沒有)。
///
/// 沒登入帳號時只顯示「需要登入帳號」;還沒配對的 HTTPS 主機說明要先配對。
struct HostNotificationsSection: View {
    let hosts: HostsModel
    let host: HostSelection
    let phase: MemberModel.Phase
    let openAccount: () -> Void
    let pair: (UUID) -> Void
    @State private var showsKinds = false

    private var needsSignIn: Bool { HostAccountRequirement.needsSignIn(.notifications, phase: phase) }

    private var push: HostPush? { hosts.hostPushes.first { $0.host == host } }

    var body: some View {
        Section {
            if needsSignIn {
                HostSignInPrompt(
                    title: "Sign-In Required", message: "Sign in to your account to get notifications from this host.",
                    identifier: "hosts.notifications.signIn", signIn: openAccount)
            } else if let push {
                if let usage = hosts.pushUsage?.usage { PushUsageRow(usage: usage) }
                switchRows(push)
                if push.support == .supported, push.model.state == .on {
                    kindsRow(push)
                    if push.model.canSendTestNotification, push.supportsTestNotification {
                        HostPushTestRow(push: push)
                    }
                }
                if case .needsHostService(_, let update) = push.support {
                    HostServicePushUpdateRow(update: update)
                }
                if push.support == .supported, let problem = push.model.problem, problem.needsOwnRow {
                    PushProblemRow(problem: problem, model: push.model, openAccount: openAccount)
                }
            }
        } header: {
            Text("Host Notifications")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Notifications show only the workspace name, never what the agent said. On Windows hosts, notifications may be delayed.")
                .foregroundStyle(.secondaryText)
        }
        .task {
            guard !needsSignIn else { return }
            await hosts.pushUsage?.load()
            // 只查已開啟的主機:未開啟的不為了顯示裝置數另開連線。
            if let push, push.support == .supported, push.model.state == .on {
                await push.model.refreshKindSettings()
                await push.model.refreshStatus()
            }
        }
    }

    // MARK: 開關

    @ViewBuilder
    private func switchRows(_ push: HostPush) -> some View {
        let model = push.model
        if case .host(let id) = push.host, push.support == .needsPairing {
            Button {
                pair(id)
            } label: {
                HostRowLabel(title: "Pair This Host First", subtitle: "Notifications can be turned on after this device pairs with the host.")
            }
            .listAction()
            .accessibilityIdentifier("hosts.notifications.pair")
        } else {
            Toggle(isOn: Binding(get: { isOnOrPending(model) }, set: { change(model, to: $0) })) {
                Text("Notifications for This Host")
            }
            .disabled(push.support != .supported || isWorking(model))
            .accessibilityValue(isOnOrPending(model) ? Text("Notifications On") : Text("Notifications Off"))
            .accessibilityIdentifier("hosts.notifications.toggle")
            if let status = statusText(push) {
                status
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hosts.notifications.status")
            }
        }
    }

    private func statusText(_ push: HostPush) -> Text? {
        switch push.support {
        case .demoHost: return Text("The demo host can’t send notifications.")
        case .unsupported: return Text("This host can’t send notifications.")
        case .needsHostService(let version, _): return Text("Needs host service \(version) or later")
        case .needsPairing: return nil
        case .supported:
            switch push.model.state {
            case .turningOff: return Text("Turning off notifications…")
            case .checking, .confirming, .turningOn: return Text("Setting up notifications…")
            case .on:
                return push.model.otherDevices > 0 ? Text("Other devices here: \(push.model.otherDevices)") : nil
            case .off:
                if case .failed(let shown) = push.model.problem { return Text("\(shown.text) Tap the switch to try again.") }
                return nil
            }
        }
    }

    private func isOnOrPending(_ model: PushModel) -> Bool {
        switch model.state {
        case .on, .turningOn, .confirming: true
        case .off, .checking, .turningOff: false
        }
    }

    private func isWorking(_ model: PushModel) -> Bool {
        switch model.state {
        case .checking, .turningOn, .turningOff: true
        case .off, .on, .confirming: false
        }
    }

    private func change(_ model: PushModel, to isOn: Bool) {
        Task { if isOn { await model.requestOn() } else { await model.turnOff() } }
    }

    // MARK: 種類(展開)

    private func kindsRow(_ push: HostPush) -> some View {
        DisclosureGroup(isExpanded: $showsKinds) {
            PushKindToggles(push: push)
            Text("Keep at least one. To get none, turn off notifications for this host. Devices that get notifications are managed in your account.")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
        } label: {
            Text("Notification Types")
                .accessibilityIdentifier("hosts.notifications.kinds")
        }
    }
}

// MARK: - Agent

/// Agent 區:逐一開關這台主機裝了哪些 Agent(#477)。開著的才顯示用量、才能在這台主機新增聊天;Agent 列表不受影響。
struct HostAgentsSection: View {
    @State private var model: HostAgentSettingsModel
    /// 這台主機的 Agent 整合(#828):已偵測、已啟用而整合沒裝好的 Agent 在該列下方顯示「需要安裝」與按鈕。
    let integration: AgentIntegrationModel?
    let isReadOnly: Bool

    init(model: @autoclosure () -> HostAgentSettingsModel, integration: AgentIntegrationModel? = nil, isReadOnly: Bool = false) {
        _model = State(wrappedValue: model())
        self.integration = integration
        self.isReadOnly = isReadOnly
    }

    var body: some View {
        Section {
            ForEach(model.rows) { row in
                Toggle(isOn: Binding(get: { row.isEnabled }, set: { model.setEnabled(row.agent, $0) })) {
                    HStack(spacing: 12) {
                        AgentKindAvatar(kind: AgentID(herdrName: row.agent.canonicalName))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: row.name)
                            if let detection = detectionText(row.detection) {
                                detection
                                    .font(.footnote)
                                    .foregroundStyle(.secondaryText)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("hosts.agents.\(row.agent.canonicalName)")
                if let integration, row.isEnabled, row.detection == .detected, integration.status(for: row.agent) != .fine,
                   integration.status(for: row.agent) != .unknown {
                    AgentIntegrationRow(
                        agentName: row.name, status: integration.status(for: row.agent), canInstall: integration.canInstall && !isReadOnly,
                        install: { Task { await integration.requestInstall(row.agent) } }, agent: row.agent)
                }
            }
        } header: {
            Text("Agent")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Turned-on Agents show their usage and can start new chats on this host. When you add a host, Purrdr finds the Agents on it. You can also turn on one it didn’t find.")
                .foregroundStyle(.secondaryText)
        }
        .task {
            await model.load()
            await integration?.refreshIfNeeded()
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

// MARK: - 主機(名稱、連線設定、外觀、進階)

/// 主機區:名稱(直接在這裡改)、連線設定(第 2 階)、外觀與「進階」展開(圖示、Codex 啟動器、You Should Know 還原)。
/// 會在主機上寫東西的項目(外觀、Codex 啟動器、還原)在唯讀裝置上停用並說明。
struct HostIdentitySection: View {
    let hosts: HostsModel
    let hostID: UUID
    let overview: HostOverview
    let settings: HostSettings?
    let isReadOnly: Bool
    let openConnectionSettings: () -> Void
    @State private var name: String
    @State private var nameProblem: String?
    @State private var showsAdvanced = false
    @FocusState private var nameFocused: Bool

    init(
        hosts: HostsModel, hostID: UUID, overview: HostOverview, settings: HostSettings?, isReadOnly: Bool,
        openConnectionSettings: @escaping () -> Void
    ) {
        self.hosts = hosts
        self.hostID = hostID
        self.overview = overview
        self.settings = settings
        self.isReadOnly = isReadOnly
        self.openConnectionSettings = openConnectionSettings
        _name = State(initialValue: overview.name)
    }

    private var iconBinding: Binding<HostIcon> {
        Binding(get: { hosts.icon(for: hostID) }, set: { hosts.setIcon($0, for: hostID) })
    }

    var body: some View {
        Section {
            LabeledContent("Name") {
                TextField("Name", text: $name, prompt: Text("Studio Mac"))
                    .multilineTextAlignment(.leading)
                    .inputFieldTint()
                    .hostNameInput()
                    .submitLabel(.done)
                    .focused($nameFocused)
                    .onSubmit(commitName)
                    .accessibilityIdentifier("hosts.name")
            }
            if let nameProblem {
                Text(verbatim: nameProblem)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hosts.name.problem")
            }
            NavigationLink(value: SettingsRoute.connectionSettings(hostID)) {
                HostRowLabel(title: "Connection Settings", detail: Text(verbatim: overview.connectionMethodTitle))
            }
            .accessibilityIdentifier("hosts.connection")
            if canChangeHostSettings, let theme = settings?.hostTheme {
                HostThemeRows(model: theme, isReadOnly: isReadOnly)
            }
            DisclosureGroup(isExpanded: $showsAdvanced) {
                HostIconGrid(selection: iconBinding)
                if canChangeHostSettings {
                    if let launcher = settings?.codexLauncher { CodexLauncherRows(model: launcher, isReadOnly: isReadOnly) }
                    if let notes = settings?.youShouldKnow { YouShouldKnowRows(model: notes, isReadOnly: isReadOnly) }
                    if isReadOnly {
                        Text("Read-only devices can’t change this")
                            .font(.footnote)
                            .foregroundStyle(.secondaryText)
                            .accessibilityIdentifier("hosts.readOnly")
                    }
                }
            } label: {
                Text("Advanced")
                    .accessibilityIdentifier("hosts.advanced")
            }
        } header: {
            Text("Host")
                .foregroundStyle(.secondaryText)
        }
        .onChange(of: nameFocused) { _, focused in
            if !focused { commitName() }
        }
        .onChange(of: overview.name) { _, newName in
            if !nameFocused { name = newName }
        }
    }

    /// 這台主機有主機設定可改(主機主題、Codex 啟動器、You Should Know):要連得上、主機有這些功能。
    private var canChangeHostSettings: Bool {
        HostHomeLayout.showsAgents(overview) && settings != nil
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != overview.name else {
            nameProblem = nil
            return
        }
        do {
            try hosts.rename(hostID, to: trimmed)
            nameProblem = nil
        } catch {
            // 空白名稱:退回原本的名稱並說明。
            name = overview.name
            nameProblem = String(localized: "A host needs a name.")
        }
    }
}

extension HostOverview {
    /// 「連線設定」列右側的連線方式。
    var connectionMethodTitle: String {
        switch connection {
        case .tailscaleSSH: String(localized: "Tailscale SSH")
        case .openSSH: String(localized: "SSH")
        case .https: String(localized: "HTTPS")
        case nil: ""
        }
    }
}

// MARK: - 主機同步

/// 主機同步區(帳號功能,#30、#742):開關在首頁;沒登入帳號時顯示「需要登入帳號」,沒有 Purrdr Plus 時說明並開付費牆。
/// 說明同步什麼、不同步什麼的文字是 `HostSyncRows.footer`。
struct HostSyncHomeSection: View {
    let model: HostSyncModel
    let plus: SubscriptionModel
    let member: MemberModel
    let hasPlus: Bool
    let openAccount: () -> Void

    private var needsSignIn: Bool { HostAccountRequirement.needsSignIn(.hostSync, phase: member.phase) }

    var body: some View {
        Section {
            if needsSignIn {
                HostSignInPrompt(
                    title: "Sign-In Required", message: "Sign in to your account to sync your hosts to your other devices.",
                    identifier: "hosts.sync.signIn", signIn: openAccount)
            } else if hasPlus {
                HostSyncRows(model: model, plus: plus, member: member)
            } else {
                NavigationLink {
                    PlusView(model: plus, member: member)
                } label: {
                    HostRowLabel(title: "Sync Hosts", subtitle: "Needs Purrdr Plus")
                }
                .accessibilityIdentifier("hosts.sync.plus")
            }
        } header: {
            Text("Host Sync")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text(HostSyncRows.footer)
                .foregroundStyle(.secondaryText)
        }
        // 訂閱狀態要讀過才知道有沒有 Plus(帳號頁與付費牆開啟時才讀):已登入時先讀一次。
        .task(id: needsSignIn) {
            if !needsSignIn { await plus.refresh() }
        }
    }
}

private extension View {
    /// 主機名稱:首字不自動大寫(跟編輯器的欄位一致)。
    func hostNameInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
