import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機詳細頁的 Claude Code hook 區塊(#784):看有沒有裝、單獨關閉;關閉先確認，唯讀裝置停用並在註腳說明。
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
                    .font(.footnote) // help:exempt 錯誤訊息,非說明
                    .accessibilityIdentifier("hostStatus.claudeHook.actionError")
            }
        } header: {
            Text("Claude Code Hook")
                .foregroundStyle(.secondaryText)
        } footer: { // help:exempt 停用原因
            footerNote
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
        .claudeHooksTurnOffConfirmation(model)
    }

    @ViewBuilder
    private var footerNote: some View {
        if case .loaded(let state) = model.content, !state.isActive, !model.isReadOnly {
            if state.lockedReason != nil {
                Text("Claude Code’s settings on this host don’t allow turning this on.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("hostStatus.claudeHook.locked")
            }
        } else if model.isReadOnly, case .loaded = model.content {
            Text("This device is paired read-only, so it can’t change the Claude Code hook.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hostStatus.claudeHook.readOnly")
        }
    }
}

extension View {
    /// 開啟 hook 的同意:統一的「寫入主機設定」sheet(每次都問、不記住,#1262)。
    /// 掛在穩定的上層(設定頁整頁、聊天的卡片),不掛在 List 的列上(列會隨狀態重建,sheet 會跟著消失)。
    func claudeHooksConsent(_ model: ClaudeHooksSettingsModel?) -> some View {
        writeHostConsent(
            .claudeHook, isPresented: model?.isConfirmingInstall ?? false, idPrefix: "hostStatus.claudeHook.consent",
            agree: { model?.acceptInstall() }, cancel: { model?.cancelConfirmation() }
        )
    }

    /// 關閉 hook 的確認:點按鈕觸發的破壞性確認 → confirmationDialog。
    func claudeHooksTurnOffConfirmation(_ model: ClaudeHooksSettingsModel) -> some View {
        // confirmationDialog:anchor 掛在呼叫端的開關上(modifier 套在觸發元素)
        confirmationDialog(
            Text("Turn Off the Claude Code Hook?"),
            isPresented: Binding(get: { model.confirmation == .turnOff }, set: { if !$0 { model.cancelConfirmation() } }),
            titleVisibility: .visible
        ) {
            Button("Turn Off Hook", role: .destructive) { model.acceptTurnOff() }
                .accessibilityIdentifier("hostStatus.claudeHook.confirm")
            Button("Cancel", role: .cancel) { model.cancelConfirmation() }
        } message: {
            Text("Purrdr stops getting live replies and approval requests from Claude Code. Your own Claude Code settings aren’t changed.")
        }
    }

    /// 聊天卡片用:開啟的同意加關閉的確認(同一個 model)。
    func claudeHooksConfirmation(_ model: ClaudeHooksSettingsModel) -> some View {
        claudeHooksConsent(model).claudeHooksTurnOffConfirmation(model)
    }
}

/// 提問或核准只能到終端機回答、而且這台主機的 Claude Code hook 還沒開啟時,卡片說明下方的入口(#989)。
/// 用設定頁同一個 `ClaudeHooksSettingsModel`(同意、唯讀與被鎖的規則都一樣);已開啟、唯讀、被鎖時不顯示;
/// 讀不到狀態時說明並給「再試一次」,不會變成什麼都沒有。Agent 整合入口還沒處理完時先不出現(`claudeHookOffer` 的規則)。
struct ClaudeHookOffer: View {
    let conversation: ConversationModel

    var body: some View {
        Group {
            switch conversation.claudeHookOffer {
            case .install:
                if let hooks = conversation.claudeHooks {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("To answer Claude’s questions and approvals from your phone, turn on phone replies.")
                            .font(.subheadline)
                            .foregroundStyle(.secondaryText)
                            .accessibilityIdentifier("prompt.claudeHook.hint")
                        Button("Turn On Phone Replies") { hooks.requestInstall() }
                            .primaryInlineButton()
                            .accessibilityIdentifier("prompt.claudeHook.turnOn")
                            .claudeHooksConfirmation(hooks)
                        if let error = hooks.actionError {
                            ErrorLabel(error.text, area: "ClaudeHookOffer", error: error.descriptor)
                                .font(.footnote) // help:exempt 錯誤訊息,非說明
                                .accessibilityIdentifier("prompt.claudeHook.error")
                        }
                    }
                }
            case .unreadable:
                VStack(alignment: .leading, spacing: 8) {
                    Text("Couldn’t check whether phone replies are on for Claude.")
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("prompt.claudeHook.unreadable")
                    Button("Try Again") { Task { await conversation.retryClaudeHook() } }
                        .secondaryInlineButton()
                        .accessibilityIdentifier("prompt.claudeHook.retry")
                }
            case nil:
                EmptyView()
            }
        }
        .task { await conversation.prepareClaudeHook() }
    }
}
