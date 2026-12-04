import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 一般設定各頁共用的外殼(#853):群組清單,列底色套在列上讓深色卡片比頁面亮(#392)。
private struct SettingsPageList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
    }
}

/// 通知頁(#853):所有主機的通知狀態,點一台進那台主機的通知子頁;通知裝置只從帳號頁進,這裡的捷徑切過去。
struct GeneralNotificationsPage: View {
    let hosts: HostsModel
    let member: MemberModel
    let flow: SettingsFlow

    private var needsSignIn: Bool { HostAccountRequirement.needsSignIn(.notifications, phase: member.phase) }

    var body: some View {
        SettingsPageList {
            Section {
                if hosts.hostPushes.isEmpty {
                    ContentUnavailableView("No Hosts", systemImage: "desktopcomputer")
                        .listRowBackground(Color.clear)
                }
                ForEach(hosts.hostPushes) { push in
                    NavigationLink(value: SettingsRoute.notifications(push.host)) {
                        HostNotificationRow(push: push, needsSignIn: needsSignIn)
                    }
                    .accessibilityIdentifier("settings.notifications.host.\(push.name)")
                }
            } header: {
                Text("Hosts")
                    .foregroundStyle(.secondaryText)
            }
            if member.phase.isSignedIn, hosts.pushDevices != nil {
                Section {
                    Button { flow.openPushDevices() } label: {
                        HStack {
                            Text("Notification Devices")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .listAction()
                    .accessibilityIdentifier("settings.notifications.devices")
                }
            }
        }
        .navigationTitle("Notifications")
        .hidesCollapsedTitle()
    }
}

/// 通知頁的一列:主機圖示、名稱與通知開或關(沒登入帳號是「需要登入」)。
private struct HostNotificationRow: View {
    let push: HostPush
    let needsSignIn: Bool

    var body: some View {
        HStack(spacing: 12) {
            HostIconBadge(push.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: push.name)
                status
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        if needsSignIn {
            Text("Sign-In Required")
        } else if push.model.state == .on {
            Text("Notifications On")
        } else {
            Text("Notifications Off")
        }
    }
}

/// 外觀頁(#853):自動、淺色、深色,即時生效。
struct AppearanceSettingsPage: View {
    @Bindable var model: SettingsModel

    var body: some View {
        SettingsPageList {
            Section {
                Picker("Appearance", selection: $model.appearance) {
                    Text("Automatic").tag(AppearancePreference.automatic)
                    Text("Light").tag(AppearancePreference.light)
                    Text("Dark").tag(AppearancePreference.dark)
                }
                // 選項攤開成勾選列(#313)。
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("settings.appearance")
            } footer: {
                Text("Automatic follows your device’s Light or Dark setting.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Appearance")
        .hidesCollapsedTitle()
    }
}

/// 聊天與輸入頁(#853):Return 送出、觸覺、送出可撤回、用量顯示。
struct ChatAndInputSettingsPage: View {
    @Bindable var model: SettingsModel

    var body: some View {
        SettingsPageList {
            Section {
                Toggle("Return Key Sends", isOn: $model.returnSends)
                    .accessibilityIdentifier("settings.returnSends")
                Toggle("Haptics", isOn: $model.hapticsEnabled)
                    .accessibilityIdentifier("settings.haptics")
            } header: {
                Text("Keyboard and Haptics")
                    .foregroundStyle(.secondaryText)
            }

            // 送出可撤回(#300):0–10 秒,0 為關閉。
            Section {
                Stepper(value: $model.undoSendSeconds, in: UndoSendSettings.range) {
                    LabeledContent("Undo Send") {
                        Text(model.undoSendSeconds == 0 ? String(localized: "Off") : String(localized: "\(model.undoSendSeconds) s"))
                            .monospacedDigit()
                    }
                }
                .accessibilityValue(Text(model.undoSendSeconds == 0
                    ? String(localized: "Off") : String(localized: "\(model.undoSendSeconds) seconds")))
                .accessibilityIdentifier("settings.undoSend")
            } footer: {
                Text("After you send, the message waits this long so you can undo it.")
                    .foregroundStyle(.secondaryText)
            }

            // 方案用量顯示已用或剩餘(#393;全域,方案用量畫面沿用)。
            Section {
                Picker("Usage Display", selection: $model.planUsageDisplay) {
                    Text("Used").tag(PlanUsageModel.Display.used)
                    Text("Remaining").tag(PlanUsageModel.Display.remaining)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("settings.planUsageDisplay")
            } header: {
                Text("Usage Display")
                    .foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Chat and Input")
        .hidesCollapsedTitle()
    }
}

/// App 鎖頁(#853)。
struct AppLockSettingsPage: View {
    let lock: AppLock

    var body: some View {
        SettingsPageList {
            AppLockSettingsSection(lock: lock)
        }
        .navigationTitle("App Lock")
        .hidesCollapsedTitle()
        // 使用者可能剛到系統設定加上或移除裝置密碼。
        .task { lock.refreshAvailability() }
    }
}

/// Demo 模式頁(#853)。
struct DemoModeSettingsPage: View {
    let demo: DemoModeActions

    var body: some View {
        SettingsPageList {
            DemoModeSettingsSection(demo: demo)
        }
        .navigationTitle("Demo Mode")
        .hidesCollapsedTitle()
    }
}

/// 支援頁(#853):歡迎頁、評分、聯絡、複製診斷資訊與診斷記錄。
struct SupportSettingsPage: View {
    @Bindable var model: SettingsModel
    let openWelcome: () -> Void

    var body: some View {
        SettingsPageList {
            Section {
                Button("Show Welcome", systemImage: "hand.wave") { openWelcome() }
                    .listAction()
                    .accessibilityIdentifier("settings.welcome")
                Button("Rate Purrdr", systemImage: "star") { model.rateApp() }
                    .listAction()
                    .accessibilityIdentifier("settings.rate")
                Button("Support", systemImage: "questionmark.circle") { model.openSupport() }
                    .listAction()
                    .accessibilityIdentifier("settings.support")
                Button(
                    model.copiedDiagnostics ? "Copied" : "Copy Diagnostics",
                    systemImage: model.copiedDiagnostics ? "checkmark" : "document.on.document"
                ) { model.copyDiagnostics() }
                    .listAction()
                    .accessibilityIdentifier("settings.copyDiagnostics")
            } footer: {
                // 隱私揭露(複製的診斷資料包含什麼)保留;其他功能說明依原型拿掉(#276)。
                Text("Diagnostics include the app version, iOS version, and number of hosts — never host names, addresses, account names, or conversations.")
                    .foregroundStyle(.secondaryText)
            }

            if model.hasHitchRecorder {
                HitchLogSection(model: model)
            }
        }
        .navigationTitle("Support")
        .hidesCollapsedTitle()
    }
}

/// 關於頁(#853):版本、隱私權政策、第三方授權。
struct AboutSettingsPage: View {
    let model: SettingsModel

    var body: some View {
        SettingsPageList {
            Section {
                LabeledContent("Version", value: model.appVersionText)
                    .accessibilityIdentifier("settings.version")
                Button("Privacy Policy", systemImage: "hand.raised") { model.openPrivacyPolicy() }
                    .listAction()
                    .accessibilityIdentifier("settings.privacy")
                NavigationLink("Third-Party Licenses") { ThirdPartyLicensesView() }
                    .accessibilityIdentifier("settings.licenses")
            }
        }
        .navigationTitle("About")
        .hidesCollapsedTitle()
    }
}
