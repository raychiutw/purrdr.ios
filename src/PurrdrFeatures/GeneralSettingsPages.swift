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

/// 外觀(#853、#1266):設定根頁自己的一個區段,選項攤開成勾選列(自動、淺色、深色,#313),即時生效,不推頁。
struct AppearanceInlineRow: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Section {
            Picker("Appearance", selection: $model.appearance) {
                Text("Automatic").tag(AppearancePreference.automatic)
                Text("Light").tag(AppearancePreference.light)
                Text("Dark").tag(AppearancePreference.dark)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("settings.appearance")
        } header: {
            Text("Appearance")
                .foregroundStyle(.secondaryText)
        }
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
            }
        }
        .navigationTitle("Chat and Input")
        .hidesCollapsedTitle()
    }
}

/// App 鎖(#284、#1266):設定根頁「一般」區的就地開關;不能用時列尾下方一行說明原因。
struct AppLockInlineRow: View {
    let lock: AppLock

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { lock.isEnabled }, set: { enabled in Task { await lock.setEnabled(enabled) } })) {
                Label { toggleTitle } icon: { Image(systemName: "lock") }
            }
            .disabled(!lock.availability.canAuthenticate || lock.isAuthenticating)
            .accessibilityIdentifier("settings.appLock")
            if let unavailableReason {
                unavailableReason
                    .font(.footnote) // help:exempt 不能用的原因(狀態訊息),非功能說明
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("settings.appLock.footer")
            }
        }
        // 使用者可能剛到系統設定加上或移除裝置密碼。
        .task { lock.refreshAvailability() }
    }

    private var toggleTitle: Text {
        switch lock.availability {
        case .available(.faceID): Text("Require Face ID")
        case .available(.touchID): Text("Require Touch ID")
        case .available(.opticID): Text("Require Optic ID")
        case .available(.passcodeOnly), .passcodeNotSet, .unavailable: Text("Require Passcode")
        }
    }

    private var unavailableReason: Text? {
        switch lock.availability {
        case .available: nil
        case .passcodeNotSet: Text("Set a device passcode in the Settings app to use App Lock.")
        case .unavailable: Text("App Lock isn’t available on this device.")
        }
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
                Button("Contact Support", systemImage: "questionmark.circle") { model.openSupport() }
                    .listAction()
                    .accessibilityIdentifier("settings.support")
                Button(
                    model.copiedDiagnostics ? "Copied" : "Copy Diagnostics",
                    systemImage: model.copiedDiagnostics ? "checkmark" : "document.on.document"
                ) { model.copyDiagnostics() }
                    .listAction()
                    .accessibilityIdentifier("settings.copyDiagnostics")
            } footer: { // help:exempt 隱私揭露:複製的診斷資料包含什麼(UI 測試守住)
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
                NavigationLink("Third-Party Licenses", value: SettingsRoute.licenses)
                    .accessibilityIdentifier("settings.licenses")
            }
        }
        .navigationTitle("About")
        .hidesCollapsedTitle()
    }
}
