import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機設定頁 Agent → Codex 的「Codex 標題設定」(#1014、purrdr.host#ADR-0028):看有沒有開、同意後開啟、還原。
/// 開啟前每次都先確認並白話列出會改的檔案;還原不用再問。文字只給動作與結果,不談設定檔格式;設定檔路徑收在「Details」裡。
/// 主機服務沒宣告這項功能時不給開關與按鈕,只顯示更新提示與指令;讀取前整區不畫(不先閃出標題或骨架);唯讀裝置只看得到狀態。
struct CodexPaneTitleSection: View {
    let model: CodexPaneTitleSettingsModel

    var body: some View {
        switch model.content {
        case .needsNewerHostService(let installed):
            // 連得上、但主機服務沒宣告這項功能:不給開關與按鈕,只給更新提示(不退回 SSH)。
            section {
                HostServiceCommandRows(
                    message: "Update the host service to use the Codex title setting. Run this on the computer:",
                    commands: HostServiceUpdates.commands(installed: installed ?? "0.0.0"), identifier: "hostStatus.codexTitle.needsUpdate")
            }
        case .loading:
            // 讀到之前什麼都不畫:太舊時不會先閃出標題與骨架再換成更新提示。
            EmptyView()
        case .loaded(let setting):
            section { loaded(setting) }
        case .failed(let message):
            section {
                ErrorLabel(message.text, area: "CodexPaneTitleSection", error: message.descriptor)
                    .accessibilityIdentifier("hostStatus.codexTitle.error")
                Button("Try Again") { Task { await model.refresh() } }
                    .listAction()
                    .accessibilityIdentifier("hostStatus.codexTitle.retry")
            }
        }
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Section {
            content()
            if let notice = model.notice {
                Text(noticeText(notice))
                    .font(.footnote)
                    .accessibilityIdentifier("hostStatus.codexTitle.notice")
            }
            if let error = model.actionError {
                ErrorLabel(error.text, area: "CodexPaneTitleSection", error: error.descriptor)
                    .font(.footnote)
                    .accessibilityIdentifier("hostStatus.codexTitle.actionError")
                if let detail = model.actionDetail {
                    DisclosureGroup("Details") {
                        Text(verbatim: detail)
                            .font(.footnote)
                            .foregroundStyle(.secondaryText)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("hostStatus.codexTitle.actionDetail")
                    }
                    .accessibilityIdentifier("hostStatus.codexTitle.actionDetails")
                }
            }
        } header: {
            Text("Codex Title Setting")
                .foregroundStyle(.secondaryText)
        } footer: {
            footer
        }
    }

    @ViewBuilder
    private func loaded(_ setting: CodexPaneTitleSetting) -> some View {
        LabeledContent("Codex Title Setting") { Text(stateText(setting.state)) }
            .accessibilityIdentifier("hostStatus.codexTitle.state")
        if model.canInstall {
            Button("Turn On…") { model.requestInstall() }
                .listAction()
                .accessibilityIdentifier("hostStatus.codexTitle.turnOn")
                .confirmationDialog(
                    Text("Turn On Codex Title Setting?"),
                    isPresented: Binding(get: { model.isConfirmingInstall }, set: { if !$0 { model.cancelConfirmation() } }),
                    titleVisibility: .visible
                ) {
                    Button("Turn On") { model.acceptInstall() }
                        .accessibilityIdentifier("hostStatus.codexTitle.confirmInstall")
                    Button("Cancel", role: .cancel) { model.cancelConfirmation() }
                } message: {
                    Text("Purrdr will change two files on this host: Codex’s settings file, and a small Purrdr note so this can be undone later. It adds one item and keeps your other settings.")
                }
        }
        if model.canRestore {
            Button("Restore") { Task { await model.restore() } }
                .listAction()
                .accessibilityIdentifier("hostStatus.codexTitle.restore")
        }
        if model.isWorking {
            ProgressView()
                .accessibilityIdentifier("hostStatus.codexTitle.working")
        }
        if let path = setting.path {
            DisclosureGroup("Details") {
                Text(verbatim: path)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("hostStatus.codexTitle.path")
            }
            .accessibilityIdentifier("hostStatus.codexTitle.details")
        }
    }

    private func stateText(_ state: CodexPaneTitleSetting.State) -> LocalizedStringKey {
        switch state {
        case .enabled: "On"
        case .notEnabled: "Off"
        case .codexNotFound: "Codex not found"
        case .configUnreadable: "Can’t turn on. Check Codex’s settings file on the host."
        case .unknown: "Unknown"
        }
    }

    private func noticeText(_ notice: CodexPaneTitleSettingsModel.Notice) -> LocalizedStringKey {
        switch notice {
        case .restartCodex: "Turned on. Codex chats that are already open need to be reopened."
        case .restored: "Restored. Settings you added yourself were left alone."
        case .restoreSkipped(.notInstalledByPurrdr): "Purrdr didn’t add this, so nothing was changed."
        case .restoreSkipped(.userConfigured): "You set this up yourself, so Purrdr left it as it is."
        case .restoreSkipped(.alreadyRemoved): "It was already removed, so nothing was changed."
        case .restoreSkipped(.unknown): "Nothing was changed."
        }
    }

    @ViewBuilder
    private var footer: some View {
        if case .loaded(let setting) = model.content {
            if model.isReadOnly {
                Text("This device is paired read-only, so it can’t change this setting.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hostStatus.codexTitle.readOnly")
            } else {
                switch setting.state {
                case .notEnabled:
                    Text("Turn this on to see live status and approve requests from your phone for Codex chats you start in Purrdr. For now this only works on Mac hosts.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hostStatus.codexTitle.offHint")
                case .enabled:
                    Text("Codex chats you start in Purrdr show live status and can be approved from your phone. Restoring removes only what Purrdr added. For now this only works on Mac hosts.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hostStatus.codexTitle.onHint")
                case .codexNotFound:
                    Text("Codex isn’t set up on this host. Open Codex there once, then come back to this page.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hostStatus.codexTitle.missing")
                case .configUnreadable:
                    Text("Codex’s settings file on this host can’t be changed safely, so this can’t be turned on. Check the file there.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hostStatus.codexTitle.unreadable")
                case .unknown:
                    Text("Purrdr can’t tell whether this is on. Update Purrdr, then try again.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hostStatus.codexTitle.unknown")
                }
            }
        }
    }
}
