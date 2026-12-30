import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 標題面板下半的權限模式選項(#380,取代 #306 的輸入列膠囊與選擇 sheet):勾選列直接展開,選定就切換(同 DESIGN.md「選擇控制」)。
/// 清單依這個聊天實際可用的模式決定(#383):預設一般／接受編輯／規劃,看過略過權限或自動才加入;「不詢問」只在目前就是它時
/// 顯示,不能切過去。Agent 在等你回覆、唯讀裝置或離線時停用並說明原因(Shift+Tab 在等回覆時會變成「核准」);
/// 切換失敗留在這裡說明並有「再試一次」。
struct PermissionModeSection: View {
    let model: ConversationModel
    /// 切換成功後呼叫(sheet 據此自動關閉);失敗時不呼叫,留在畫面說明。
    var onSwitched: (() -> Void)?

    private var selection: Binding<AgentPermissionMode> {
        Binding(
            get: { model.switchingPermissionMode ?? model.permissionMode ?? .normal },
            set: { mode in
                guard mode.isSwitchable else { return }
                Task {
                    await model.setPermissionMode(mode)
                    if model.permissionMode == mode, model.controlSwitchFailure == nil { onSwitched?() }
                }
            }
        )
    }

    var body: some View {
        Section {
            Picker(String(localized: "Permission Mode"), selection: selection) {
                ForEach(model.permissionModeOptions, id: \.self) { mode in
                    Text(verbatim: mode.displayName).tag(mode)
                        .disabled(!mode.isSwitchable)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(!model.canSwitchPermissionMode)
            .accessibilityIdentifier("permissionMode.picker")
        } header: {
            Group {
                HStack(spacing: 6) {
                    Text("Permission Mode")
                    if model.isSwitchingPermissionMode {
                        ProgressView().controlSize(.mini)
                    }
                }
            }
            .sheetGlassText()
        } footer: { // help:exempt 停用原因
            Group {
                if let lock = model.permissionModeLock {
                    Text(lock.explanation(for: .permissionMode))
                        .accessibilityIdentifier("permissionMode.lock")
                }
            }
            .sheetGlassText()
        }
        NextTurnSection(model: model, controls: [.permissionMode])
        if let failure = model.controlSwitchFailure, failure.control == .permissionMode {
            Section {
                ErrorLabel(failure.text, area: "PermissionMode", error: failure.errorDescriptor)
                    .font(.footnote) // help:exempt 錯誤訊息,非說明
                    .accessibilityIdentifier("permissionMode.failure")
                if failure.canRetry {
                    Button("Try Again") {
                        Task { await model.retryControlSwitch() }
                    }
                    .listAction()
                    .disabled(model.isSwitchingPermissionMode)
                    .accessibilityIdentifier("permissionMode.retry")
                }
            }
        }
    }
}

extension ControlSwitchFailure {
    /// 白話說明這次切換為什麼沒成功:每個主機回報的原因各一句(#1407)。
    var text: String {
        switch (control, kind) {
        case (.ultracode, .agentUnsupported), (.ultracode, .valueNotOffered):
            String(localized: "This chat can’t use Ultracode, so nothing was changed.")
        case (_, .inputNotEmpty):
            String(localized: "There’s unsent text in the input box on your host. Send or clear it there, then try again.")
        case (_, .confirmNotSessionOnly):
            String(localized: "This can’t be changed for just this chat right now, so nothing was changed. Change it in its terminal.")
        case (_, .working):
            String(localized: "The agent is working. Try again once it’s done.")
        case (_, .waitingForAnswer):
            String(localized: "The agent is waiting for your reply. Answer first, then try again.")
        case (.model, .agentUnsupported):
            String(localized: "This agent doesn’t support changing the model from Purrdr. Change it in its terminal.")
        case (.effort, .agentUnsupported):
            String(localized: "This agent doesn’t support changing the effort from Purrdr. Change it in its terminal.")
        case (_, .agentUnsupported):
            String(localized: "This agent doesn’t support changing the mode from Purrdr. Change it in its terminal.")
        case (.model, .valueNotOffered):
            String(localized: "This agent doesn’t offer that model right now, so nothing was changed.")
        case (.effort, .valueNotOffered):
            String(localized: "The current model doesn’t offer that effort level, so nothing was changed.")
        case (_, .valueNotOffered):
            String(localized: "That mode isn’t available for this chat, so nothing was changed.")
        case (_, .screenUnreadable):
            String(localized: "The host couldn’t confirm the change on the screen. Try again, or check the terminal.")
        case (_, .panelNotFound):
            String(localized: "The agent didn’t open its settings list, so nothing was changed. Try again, or check the terminal.")
        case (_, .notReached):
            String(localized: "The agent ended up with a different setting than the one you picked. Try again, or check the terminal.")
        case (_, .modeNotInCycle):
            if permissionModeTarget == .auto {
                String(localized: "Auto isn’t turned on for this chat, so it can’t be switched to here.")
            } else {
                String(localized: "Bypass Permissions isn’t turned on for this chat. Start a new chat with it turned on to use it.")
            }
        case (_, .refused):
            String(localized: "The agent turned down this change, so nothing was changed.")
        case (_, .unconfirmed):
            String(localized: "The change was sent but never confirmed, so it may already be in effect. Check the current setting before you pick again.")
        case (_, .notApplied):
            String(localized: "The host couldn’t confirm the change. Try again, or check the terminal.")
        case (_, .paneChanged):
            String(localized: "This pane is running a different chat now, so nothing was changed.")
        case (_, .readOnlyDevice):
            String(localized: "This device is paired read-only, so it can’t change this.")
        case (_, .hostServiceOutdated):
            String(localized: "Update the host service to change this from Purrdr.")
        case (_, .requestFailed):
            String(localized: "Couldn’t reach the host. Try again, or check the terminal.")
        }
    }
}

/// Codex 面板的核准政策(#383):只顯示、不能在手機切換。
struct ApprovalPolicySection: View {
    let policy: String

    var body: some View {
        Section {
            LabeledContent("Approval Policy") {
                Text(verbatim: Self.displayName(of: policy))
                    .foregroundStyle(.palette(.inkSecondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("approvalPolicy.row")
        }
    }

    /// 已知的政策用好懂的名稱,不認得的照原文。
    static func displayName(of policy: String) -> String {
        switch policy {
        case "untrusted": String(localized: "Ask for Most Actions")
        case "on-request": String(localized: "Ask When Needed")
        case "on-failure": String(localized: "Ask After a Failure")
        case "never": String(localized: "Never Ask")
        default: policy
        }
    }
}
