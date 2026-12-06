import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機首頁的 Claude Code hook 區塊(#784):看有沒有裝、單獨關閉;關閉先確認，唯讀裝置停用並在註腳說明。
/// 主機服務太舊(沒有這項功能)或主機上沒有 Claude Code 時整個區塊不出現，更新提示在主機服務區塊。
struct ClaudeHooksSection: View {
    let model: ClaudeHooksSettingsModel

    var body: some View {
        switch model.content {
        case .needsNewerHostService:
            EmptyView()
        case .loading:
            section { skeleton }
        case .loaded(let state):
            if state.claudeFound { section { hookToggle(state) } }
        case .failed(let message):
            section {
                ErrorLabel(message.text, area: "ClaudeHooksSection", error: message.descriptor)
                    .accessibilityIdentifier("hostStatus.claudeHook.error")
                Button("Try Again") { Task { await model.refresh() } }
                    .listAction()
                    .accessibilityIdentifier("hostStatus.claudeHook.retry")
            }
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 10) {
            SkeletonBlock(height: 17).containerRelativeFrame(.horizontal) { width, _ in width * 0.4 }
        }
        .skeleton(identifier: "hostStatus.claudeHook.loading")
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Section {
            content()
            if let error = model.actionError {
                ErrorLabel(error.text, area: "ClaudeHooksSection", error: error.descriptor)
                    .font(.footnote)
                    .accessibilityIdentifier("hostStatus.claudeHook.actionError")
            }
        } header: {
            Text("Claude Code Hook")
                .foregroundStyle(.secondaryText)
        } footer: {
            footer
        }
    }

    private func hookToggle(_ state: ClaudeHooksState) -> some View {
        Toggle(
            "Claude Code Hook",
            isOn: Binding(
                get: { state.isActive },
                set: { isOn in if isOn { model.requestInstall() } else { model.requestTurnOff() } })
        )
        .disabled(!model.canTurnOff && !model.canInstall)
        .accessibilityIdentifier("hostStatus.claudeHook.toggle")
        // confirmationDialog:anchor 觸發的是開關(Toggle),對話框掛在開關上;開啟與關閉共用同一個,內容依目前要確認的動作換
        .confirmationDialog(
            model.isConfirmingInstall ? Text("Turn On the Claude Code Hook?") : Text("Turn Off the Claude Code Hook?"),
            isPresented: isConfirming, titleVisibility: .visible
        ) {
            if model.isConfirmingInstall {
                Button("Turn On Hook") { Task { await model.confirmInstall() } }
                    .accessibilityIdentifier("hostStatus.claudeHook.confirmInstall")
            } else {
                Button("Turn Off Hook", role: .destructive) { Task { await model.confirm() } }
                    .accessibilityIdentifier("hostStatus.claudeHook.confirm")
            }
            Button("Cancel", role: .cancel) { model.cancelConfirmation() }
        } message: {
            if model.isConfirmingInstall {
                Text("Purrdr adds one item to Claude Code on this host, so you can answer its questions and approve its requests from your phone. Nothing else is changed.")
            } else {
                Text("Purrdr stops getting live replies and approval requests from Claude Code. Your own Claude Code settings aren’t changed.")
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if case .loaded(let state) = model.content, !state.isActive, !model.isReadOnly {
            if state.lockedReason != nil {
                Text("Claude Code’s settings on this host don’t allow turning this on.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hostStatus.claudeHook.locked")
            } else {
                Text("Turn this on to answer Claude Code’s questions and approve its requests from your phone.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hostStatus.claudeHook.offHint")
            }
        } else if model.isReadOnly, case .loaded = model.content {
            Text("This device is paired read-only, so it can’t change the Claude Code hook.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hostStatus.claudeHook.readOnly")
        }
    }

    private var isConfirming: Binding<Bool> {
        Binding(get: { model.isConfirmingTurnOff || model.isConfirmingInstall }, set: { if !$0 { model.cancelConfirmation() } })
    }
}
