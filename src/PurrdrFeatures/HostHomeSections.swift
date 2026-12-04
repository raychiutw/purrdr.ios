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
        if let push, !needsSignIn, push.support == .supported, push.model.state == .on {
            kindsSection(push)
            if push.model.canSendTestNotification, push.supportsTestNotification {
                Section { HostPushTestRow(push: push) }
            }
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

    // MARK: 種類(勾選列)

    private func kindsSection(_ push: HostPush) -> some View {
        Section {
            PushKindToggles(push: push)
        } header: {
            Text("Notification Types")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hosts.notifications.kinds")
        } footer: {
            Text("Keep at least one. To get none, turn off notifications for this host. Devices that get notifications are managed in your account.")
                .foregroundStyle(.secondaryText)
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
                HostRowLabel(title: "Appearance")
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
