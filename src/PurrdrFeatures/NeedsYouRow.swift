import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 對話列表裡的「需要你」列:已送達的回答(問題與選了什麼),接著是等待回答的核准卡或提問卡。
/// 請求一律來自主機(有 hook 的 Pane 是 hook、沒有的是主機讀畫面判讀,ADR-0037);app 不讀畫面。
/// 卡片是列表的一列、和訊息同一個捲動容器(#680):鍵盤升起、列表縮短時用捲動看完整題目與每個選項。
struct NeedsYouRow: View {
    let model: ConversationModel

    var body: some View {
        VStack(spacing: ComposerKeyboardLayout.spacing) {
            if let answered = model.lastAnswer {
                AnsweredPromptView(answered: answered)
            }
            // 手機核准卡(#762)與提問卡:主機服務推來的請求。
            if let requests = model.agentRequests, let card = requests.awaitingQuestionCard(forPane: model.paneID) ?? model.approvalCard {
                if card.request.question != nil {
                    QuestionCard(requests: requests, card: card, conversation: model)
                } else {
                    PermissionApprovalCard(model: requests, card: card, conversation: model)
                }
            }
            if model.needsHostServiceUpdateToAnswer {
                HostServiceUpdateForAnswerHint()
            }
        }
    }
}

/// 已送達的回答：問題與選了什麼。
struct AnsweredPromptView: View {
    let answered: AnsweredPrompt

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                if let question = answered.question {
                    Text(verbatim: question)
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                }
                Text("You chose: \(answered.choice)")
                    .font(.subheadline)
            }
        } icon: {
            Image(systemName: "checkmark.circle.fill") // iconColor:exempt 成功打勾
                .foregroundStyle(.tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("prompt.answered")
    }
}

/// 主機服務太舊(沒有 `screen_requests`):Agent 在等你,但手機看不到題目;只說白話的下一步,不退回讀畫面(ADR-0037)。
struct HostServiceUpdateForAnswerHint: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text("This agent is waiting for you.")
                    .font(.subheadline.bold())
                Text("Answer it in the terminal, or update the host service to answer here.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(StatusTone.attention.style)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("prompt.updateHostService")
    }
}
