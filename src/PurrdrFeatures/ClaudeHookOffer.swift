import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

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
