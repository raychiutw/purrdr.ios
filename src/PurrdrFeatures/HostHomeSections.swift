import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機首頁(#742,方案 B「攤平首頁」)各區塊的畫面。區塊順序與出現與否由 `HostHomeLayout` 決定,
/// 這裡只畫一個區塊;常用的開關(通知、Agent)直接在首頁,低頻的收進系統的展開列(DisclosureGroup)。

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

/// 中繼主機在會員沒登入時的狀態(#1208 B):一句說明加兩個動作,一步一句,不寫技術名詞。
/// 「改用其他連線方式」不需要先登入:開連線設定,選回 Tailscale 或 SSH(先前的設定會預填)。
struct RelaySignedOutStatusRow: View {
    let name: String
    let signIn: () -> Void
    let switchConnection: () -> Void

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("Relay Mode needs you signed in", systemImage: ErrorLabel.symbolName)
                    .font(.headline)
                Text("Sign in to your account to connect to \(name) through Relay Mode.")
                    .font(.footnote) // help:exempt 主機狀態,非說明
                    .foregroundStyle(.secondaryText)
                Button("Sign In", action: signIn)
                    .primaryInlineButton()
                    .accessibilityIdentifier("hosts.relay.signIn")
                Button("Use Another Way to Connect", action: switchConnection)
                    .secondaryInlineButton()
                    .accessibilityIdentifier("hosts.relay.switchConnection")
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hosts.status")
        }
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
    /// 打開「通知帶內容」前的確認(#961)。
    @State private var confirmingPreview = false

    private var needsSignIn: Bool { HostAccountRequirement.needsSignIn(.notifications, phase: phase) }

    private var push: HostPush? { hosts.hostPushes.first { $0.host == host } }

    var body: some View {
        Group { sections }
        .task {
            await load()
        }
    }

    @ViewBuilder
    private var sections: some View {
        Section {
            if needsSignIn {
                HostSignInPrompt(
                    title: "Sign-In Required", message: "Sign in to your account to get notifications from this host.",
                    identifier: "hosts.notifications.signIn", signIn: openAccount)
            } else if let push {
                switchRows(push)
                if case .needsHostService(_, let update) = push.support {
                    HostServicePushUpdateRow(update: update)
                }
                if push.support == .supported, let problem = push.model.problem, problem.needsOwnRow {
                    PushProblemRow(problem: problem, model: push.model, openAccount: openAccount)
                }
            }
        } header: {
            HStack {
                Text("Host Notifications")
                    .foregroundStyle(.secondaryText)
                Spacer()
                HelpInfoButton(topic: .notificationPrivacy)
            }
        }
        if let push, !needsSignIn, push.support == .supported, push.model.state == .on {
            kindsSection(push)
            if push.model.supportsPreview { previewSection(push.model) }
            if push.model.supportsShellDone { shellDoneSection(push.model) }
            if push.model.canSendTestNotification, push.supportsTestNotification {
                Section { HostPushTestRow(push: push) }
            }
        }
    }

    private func load() async {
        guard !needsSignIn else { return }
        // 只查已開啟的主機:未開啟的不為了顯示裝置數另開連線。
        if let push, push.support == .supported, push.model.state == .on {
            await push.model.refreshKindSettings()
            await push.model.refreshStatus()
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
                    .font(.footnote) // help:exempt 狀態文字,非說明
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
                return push.model.otherDevices > 0 ? Text("Other devices getting notifications: \(push.model.otherDevices)") : nil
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

    // MARK: 種類(勾選列)

    /// 「通知帶內容」(#961):預設關,打開前先確認(內容會經過 Purrdr 後台與 Apple,鎖定畫面可能被旁人看到)。
    private func previewSection(_ model: PushModel) -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.includePreview },
                set: { isOn in
                    if isOn { confirmingPreview = true } else { Task { await model.setIncludePreview(false) } }
                })
            ) {
                Text("Show Message Preview")
            }
            .disabled(model.isUpdatingPreview)
            .accessibilityValue(model.includePreview ? Text("Message Preview On") : Text("Message Preview Off"))
            .accessibilityIdentifier("hosts.notifications.preview")
        }
        .alert("Show Message Preview?", isPresented: $confirmingPreview) {
            Button("Turn On") { Task { await model.setIncludePreview(true) } }
                .accessibilityIdentifier("hosts.notifications.preview.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Notifications will show the start of the agent’s last reply. It goes through Purrdr and Apple. Other people may see it on your Lock Screen.")
        }
    }

    /// 「指令完成」(purrdr.host#246):終端機裡的指令跑完時的通知。預設開;唯讀裝置不能改(停用並說明)。
    private func shellDoneSection(_ model: PushModel) -> some View {
        let isReadOnly = hosts.overview(for: host)?.status == .readOnly
        return Section {
            Toggle(isOn: Binding(
                get: { model.notifyShellDone },
                set: { isOn in Task { await model.setNotifyShellDone(isOn) } })
            ) {
                Text("Command Finished")
            }
            .disabled(model.isUpdatingShellDone || isReadOnly)
            .accessibilityValue(model.notifyShellDone ? Text("Command Finished Notifications On") : Text("Command Finished Notifications Off"))
            .accessibilityIdentifier("hosts.notifications.shellDone")
        } footer: { // help:exempt 唯讀裝置的停用原因
            if isReadOnly {
                Text("This device can only view this host, so it can’t change this.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hosts.notifications.shellDone.readOnly")
            } else {
                Text("Get a notification when a command in a terminal finishes.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private func kindsSection(_ push: HostPush) -> some View {
        Section {
            PushKindToggles(push: push)
        } header: {
            Text("Notification Types")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hosts.notifications.kinds")
        }
    }
}

// MARK: - 主機(名稱、連線設定、外觀、進階)

/// 主機區(#855):四列都推入子頁——名稱(單欄位編輯頁)、連線設定、外觀(圖示、主題色)、進階(Codex 啟動器、還原筆記)。
/// 會在主機上寫東西的項目在唯讀裝置的子頁停用並說明。
struct HostIdentitySection: View {
    let overview: HostOverview
    let hostID: UUID
    /// 進階頁有東西可改:要連得上、主機有這些功能。
    let showsAdvanced: Bool

    var body: some View {
        Section {
            NavigationLink(value: SettingsRoute.hostName(hostID)) {
                HostRowLabel(title: "Name", detail: Text(verbatim: overview.name))
            }
            .accessibilityIdentifier("hosts.nameRow")
            NavigationLink(value: SettingsRoute.connectionSettings(hostID)) {
                HostRowLabel(title: "Connection Settings", detail: Text(verbatim: overview.connectionMethodTitle))
            }
            .accessibilityIdentifier("hosts.connection")
            NavigationLink(value: SettingsRoute.appearance(hostID)) {
                HostRowLabel(title: "Host Appearance")
            }
            .accessibilityIdentifier("hosts.appearance")
            if showsAdvanced {
                NavigationLink(value: SettingsRoute.advanced(hostID)) {
                    HostRowLabel(title: "Advanced")
                }
                .accessibilityIdentifier("hosts.advanced")
            }
        } header: {
            Text("Host")
                .foregroundStyle(.secondaryText)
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
        case .relay: String(localized: "Relay Mode")
        case nil: ""
        }
    }
}

extension View {
    /// 主機名稱:首字不自動大寫(跟編輯器的欄位一致)。
    func hostNameInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
