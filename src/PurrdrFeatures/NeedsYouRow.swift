import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 對話列表裡的「需要你」列:等待回答的核准卡或提問卡(答成功就收掉,不留本機回音)。
/// 請求一律來自主機(有 hook 的 Pane 是 hook、沒有的是主機讀畫面判讀,ADR-0037);app 不讀畫面。
/// 卡片是列表的一列、和訊息同一個捲動容器(#680):鍵盤升起、列表縮短時用捲動看完整題目與每個選項。
struct NeedsYouRow: View {
    let model: ConversationModel

    var body: some View {
        VStack(spacing: ComposerKeyboardLayout.spacing) {
            let elsewhere = model.answerAtSourceName
            // 手機核准卡(#762)與提問卡:主機服務推來的請求。
            if let requests = model.agentRequests, let card = requests.awaitingQuestionCard(forPane: model.paneID) ?? model.approvalCard {
                // 畫面的身分就是請求:換了請求不沿用上一張卡的任何畫面狀態。
                Group {
                    if card.request.question != nil {
                        QuestionCard(
                            requests: requests, card: card, conversation: model, answerElsewhere: elsewhere, sourceName: model.sourceName)
                    } else {
                        PermissionApprovalCard(
                            model: requests, card: card, conversation: model, answerElsewhere: elsewhere, sourceName: model.sourceName)
                    }
                }
                .id(card.id)
            } else if let elsewhere {
                // 主機看不完整的請求不會送卡片:只說去哪裡答,不放空卡。
                AnswerAtSourceHint(name: elsewhere)
            }
            if model.isReadingSourceRequest {
                ReadingSourceRequestHint()
            }
            if model.needsHostServiceUpdateToAnswer {
                HostServiceUpdateForAnswerHint()
            }
        }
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

/// 這段對話在等回答、但只能到來源那邊回答(用主機給的顯示名稱)。
struct AnswerAtSourceHint: View {
    let name: String

    static func text(name: String) -> String { String(localized: "This agent is waiting for you. Answer it in \(name).") }
    static var unprovenText: String {
        String(localized: "Couldn’t confirm your last answer got through. If it’s still waiting, you can answer again.")
    }

    var body: some View {
        Label {
            Text(verbatim: Self.text(name: name))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(AgentStatus.blocked.tone.style)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("prompt.answerAtSource")
    }
}

/// 來源對話已經在等你,但題目還沒送到。
struct ReadingSourceRequestHint: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Loading what the agent is asking…")
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("prompt.readingRequest")
    }
}
