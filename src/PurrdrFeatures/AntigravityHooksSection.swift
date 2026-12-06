import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機設定頁 Agent → Antigravity 的手機核准區塊(#970):看有沒有開、開啟與關閉;兩者都先確認,唯讀裝置停用並在註腳說明。
/// 同意畫面要講清楚「指令會先問手機、等你回答時電腦上看不到提問」(purrdr.host#207 的語意)。
/// 主機服務太舊(沒有這項功能)時在區塊裡直接說明要更新(主機服務區塊只依單一最低版本提示,0.23 以前的版本不會被它提示);
/// 主機上找不到 Antigravity 時顯示停用的開關並說明下一步。
struct AntigravityHooksSection: View {
    let model: AntigravityHooksSettingsModel

    var body: some View {
        switch model.content {
        case .needsNewerHostService:
            section {
                Text("Update the host service to use phone approval for Antigravity.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hostStatus.antigravityHook.needsUpdate")
            }
        case .loading:
            section { skeleton }
        case .loaded(let state):
            section { toggle(state) }
        case .failed(let message):
            section {
                ErrorLabel(message.text, area: "AntigravityHooksSection", error: message.descriptor)
                    .accessibilityIdentifier("hostStatus.antigravityHook.error")
                Button("Try Again") { Task { await model.refresh() } }
                    .listAction()
                    .accessibilityIdentifier("hostStatus.antigravityHook.retry")
            }
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 10) {
            SkeletonBlock(height: 17).containerRelativeFrame(.horizontal) { width, _ in width * 0.4 }
        }
        .skeleton(identifier: "hostStatus.antigravityHook.loading")
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Section {
            content()
            if let error = model.actionError {
                ErrorLabel(error.text, area: "AntigravityHooksSection", error: error.descriptor)
                    .font(.footnote)
                    .accessibilityIdentifier("hostStatus.antigravityHook.actionError")
            }
        } header: {
            Text("Phone Approval")
                .foregroundStyle(.secondaryText)
        } footer: {
            footer
        }
    }

    private func toggle(_ state: AntigravityHooksState) -> some View {
        Toggle(
            "Phone Approval",
            isOn: Binding(
                get: { state.isActive },
                set: { isOn in if isOn { model.requestInstall() } else { model.requestTurnOff() } })
        )
        .disabled(!model.canTurnOff && !model.canInstall)
        .accessibilityIdentifier("hostStatus.antigravityHook.toggle")
        // confirmationDialog:anchor 觸發的是這個開關(Toggle),開啟與關閉共用同一個,內容依目前要確認的動作換
        .confirmationDialog(
            model.isConfirmingInstall ? Text("Turn On Phone Approval?") : Text("Turn Off Phone Approval?"),
            isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.cancelConfirmation() } }),
            titleVisibility: .visible
        ) {
            if model.isConfirmingInstall {
                Button("Turn On") { model.acceptInstall() }
                    .accessibilityIdentifier("hostStatus.antigravityHook.confirmInstall")
            } else {
                Button("Turn Off", role: .destructive) { model.acceptTurnOff() }
                    .accessibilityIdentifier("hostStatus.antigravityHook.confirm")
            }
            Button("Cancel", role: .cancel) { model.cancelConfirmation() }
        } message: {
            if model.isConfirmingInstall {
                Text("Once on, every command Antigravity wants to run asks your phone first, even ones it would run on its own. While it waits for you, the host shows no question. If Antigravity’s own safety check still wants a command confirmed, it asks again on the host after you allow it.")
            } else {
                Text("Antigravity goes back to asking on the host. Your own Antigravity settings aren’t changed.")
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.isAntigravityMissing {
            Text("Open Antigravity on this host once, then come back to this page.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hostStatus.antigravityHook.missing")
        } else if case .loaded(let state) = model.content, !state.isActive, !model.isReadOnly {
            if state.lockedReason != nil {
                Text("Antigravity’s settings on this host don’t allow turning this on.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hostStatus.antigravityHook.locked")
            } else {
                Text("Turn this on to approve or deny Antigravity’s commands from your phone.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hostStatus.antigravityHook.offHint")
            }
        } else if model.isReadOnly, case .loaded = model.content {
            Text("This device is paired read-only, so it can’t change phone approval.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hostStatus.antigravityHook.readOnly")
        }
    }
}
