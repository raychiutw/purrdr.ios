import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 提問卡(#807):題目與選項在對話列表裡隨訊息捲動;頁籤與動作固定在底部(`QuestionDock`),取代輸入框。
/// 只看請求內容與能力,不看是哪種 Agent。
struct QuestionCard: View {
    let requests: AgentRequestsModel
    let card: AgentRequestCard
    /// 只能到終端機回答時,卡片下方的 Agent 整合與 Claude Code hook 入口要用的聊天(沒有就不顯示入口)。
    var conversation: ConversationModel?
    /// 這張請求不能在這裡答時的來源顯示名稱:只顯示題目與去哪裡答,不給動作。
    var answerElsewhere: String?
    /// 其他對話來源的顯示名稱;herdr 的聊天是 `nil`。
    var sourceName: String?

    var body: some View {
        if let content = card.request.question {
            AgentRequestCardFrame(
                title: title, symbolName: "questionmark.circle.fill", identifier: "question.card",
                dismiss: card.isAwaiting ? nil : { requests.dismiss(card.id) }
            ) {
                queueLabel
                if card.isAwaiting {
                    awaiting(content)
                } else if let resolution = card.resolution {
                    QuestionResolutionView(resolution: resolution, place: sourceName)
                }
            }
            .endedCardExpiry(model: requests, card: card)
        }
    }

    private var title: String {
        card.isAwaiting ? String(localized: "Question") : String(localized: "Answer")
    }

    /// 同一個 Pane 有好幾個提問時:第幾個與來自哪個 session。
    @ViewBuilder
    private var queueLabel: some View {
        if card.isAwaiting, let position = requests.questionQueuePosition(ofRequest: card.id), position.total > 1 {
            let source = position.source
            Text("Waiting \(position.index) of \(position.total) · From session \(source)")
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityIdentifier("question.queue")
        }
    }

    @ViewBuilder
    private func awaiting(_ content: HostServiceProtocol.QuestionContent) -> some View {
        if ApprovalText.hasInvisibleCharacters(content) {
            AgentRequestWarning(
                text: String(localized: "This question has hidden characters, so what you see may not be the real text."),
                identifier: "question.warning")
        }
        if let answerElsewhere {
            ForEach(content.questions.indices, id: \.self) { index in
                Text(verbatim: content.questions[index].question)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AgentRequestNote(text: AnswerAtSourceHint.text(name: answerElsewhere), identifier: "question.answerAtSource")
        } else if content.terminalOnly == true || !requests.supportsQuestions {
            QuestionTerminalOnlyView(content: content, conversation: conversation)
        } else if let model = requests.questionCardModel(forRequest: card.id) {
            QuestionStepView(model: model)
        }
    }
}

/// 只能到終端機回答:照常顯示在問什麼,不給作答動作。
private struct QuestionTerminalOnlyView: View {
    let content: HostServiceProtocol.QuestionContent
    var conversation: ConversationModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(content.questions.indices, id: \.self) { index in
                Text(verbatim: content.questions[index].question)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Answer this in the terminal.")
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityIdentifier("question.terminalOnly")
            if let conversation {
                TerminalAnswerIntegrationOffer(model: conversation)
            }
        }
    }
}

/// 提問結束後的結果:自己送出被採用、已在主機上回答(顯示實際答案)、沒送出或還沒確認。
private struct QuestionResolutionView: View {
    let resolution: AgentRequestResolution
    var place: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let text = Self.text(for: resolution, at: place) {
                Text(verbatim: text)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .answeredElsewhere(let actual) = resolution {
                ForEach(actual.indices, id: \.self) { index in
                    Text(verbatim: "\(actual[index].question)：\(actual[index].answer)")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("question.resolution")
    }

    /// 已回答與沒人回答就不再等的卡片直接收掉、沒有說明(`nil`);別處先答、來不及、逾時、無法確認才顯示說明。
    static func text(for resolution: AgentRequestResolution, at place: String?) -> String? {
        switch resolution {
        case .answered, .answeredOnTerminal, .gone: nil
        case .answeredElsewhere, .permissionAnsweredElsewhere: String(localized: "Already answered on the host.")
        case .timedOut: ApprovalResolutionText.timedOut(at: place)
        case .answerMissed: String(localized: "The agent isn’t waiting for this anymore.")
        // `.deniedReasonNotDelivered` 是權限專屬結果、提問卡不會出現;萬一出現也不說「答案已採用」。
        case .unconfirmed, .deniedReasonNotDelivered: ApprovalResolutionText.unconfirmed(at: place)
        }
    }
}

/// 目前這一步:一題的選項,或檢閱頁。
private struct QuestionStepView: View {
    let model: QuestionCardModel

    var body: some View {
        let session = model.session
        VStack(alignment: .leading, spacing: 10) {
            if session.isReview {
                QuestionReviewView(model: model)
            } else {
                QuestionPageView(model: model, index: session.step)
                    .id(session.step)
            }
        }
        .disabled(!model.canEdit)
    }
}

private struct QuestionPageView: View {
    let model: QuestionCardModel
    let index: Int
    @State private var expandedPreviews: Set<Int> = []
    @State private var isCustomOpen = false

    private var question: HostServiceProtocol.Question { model.session.questions[index] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Text(verbatim: question.question)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(question.options.indices, id: \.self) { option in
                optionRow(option)
            }
            if model.session.allowsCustomText(of: index) {
                customEntry
            }
        }
        .onAppear { isCustomOpen = !model.session.customText(of: index).isEmpty }
    }

    private var header: some View {
        let total = model.session.questions.count
        let kind = question.multiSelect ? String(localized: "Choose any") : String(localized: "Choose one")
        let position = String(localized: "Question \(index + 1) of \(total)")
        return Text(verbatim: "\(position) · \(kind)")
            .font(.footnote)
            .foregroundStyle(.palette(.inkSecondary))
            .accessibilityLabel(Text(verbatim: "\(position), \(kind)"))
    }

    @ViewBuilder
    private func optionRow(_ option: Int) -> some View {
        let item = question.options[option]
        let isSelected = model.session.isSelected(option: option, in: index)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await model.tapOption(option) }
            } label: {
                QuestionOptionLabel(title: item.label, detail: item.description, isSelected: isSelected)
            }
            .buttonStyle(.pressableRow(cornerRadius: RequestCardMetrics.optionCornerRadius))
            .accessibilityValue(isSelected ? Text("Selected") : Text(verbatim: ""))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("question.option.\(option)")
            if let preview = item.preview, !preview.isEmpty {
                previewToggle(option, preview: preview)
            }
        }
    }

    @ViewBuilder
    private func previewToggle(_ option: Int, preview: String) -> some View {
        let isExpanded = expandedPreviews.contains(option)
        Button(isExpanded ? LocalizedStringKey("Hide Preview") : LocalizedStringKey("Show Preview")) {
            if isExpanded {
                expandedPreviews.remove(option)
            } else {
                expandedPreviews.insert(option)
            }
        }
        .font(.footnote)
        .foregroundStyle(.palette(.accentText))
        .padding(.leading, 14)
        if isExpanded {
            ScrollView(.horizontal) {
                Text(verbatim: preview)
                    .font(.purrdr(.codeBlock))
                    .fixedSize()
                    .textSelection(.enabled)
                    .padding(8)
            }
            .box(cornerRadius: 8)
            .accessibilityIdentifier("question.preview.\(option)")
        }
    }

    @ViewBuilder
    private var customEntry: some View {
        let hasText = !model.session.customText(of: index).isEmpty
        Button {
            isCustomOpen.toggle()
        } label: {
            QuestionOptionLabel(
                title: String(localized: "Write your own"),
                detail: question.multiSelect ? String(localized: "Can be combined with your selections") : nil,
                isSelected: isCustomOpen && hasText)
        }
        .buttonStyle(.pressableRow(cornerRadius: RequestCardMetrics.optionCornerRadius))
        .accessibilityIdentifier("question.custom")
        if isCustomOpen {
            TextField("Type your answer", text: customBinding, axis: .vertical)
                .lineLimit(2...8)
                .inputFieldTint()
                .padding(10)
                .requestField()
                .accessibilityIdentifier("question.customInput")
        }
    }

    private var customBinding: Binding<String> {
        Binding(
            get: { model.session.customText(of: index) },
            set: { model.setCustomText($0) })
    }
}

/// 選項列:標籤、完整說明、列尾打勾。
private struct QuestionOptionLabel: View {
    let title: String
    let detail: String?
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "checkmark")
                .opacity(isSelected ? 1 : 0)
                .frame(width: RequestCardMetrics.accessorySize, height: RequestCardMetrics.accessorySize)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.palette(.ink))
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: RequestCardMetrics.optionHeight, alignment: .leading)
        .box(cornerRadius: RequestCardMetrics.optionCornerRadius)
        .contentShape(.rect)
    }
}

/// 檢閱頁:每題的答案一行,沒答的標出來;沒答完的警告在底部動作區。
/// 只顯示、不可點(#1386):連點選項時不會落在這裡而跳回某題;要重答走下方題號分頁。
private struct QuestionReviewView: View {
    let model: QuestionCardModel

    var body: some View {
        let session = model.session
        VStack(alignment: .leading, spacing: 10) {
            Text("Review your answers")
                .font(.body.weight(.semibold))
            ForEach(session.questions.indices, id: \.self) { index in
                let question = session.questions[index].question
                let answer = answerText(session.answerParts(of: index))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: question)
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                        .multilineTextAlignment(.leading)
                    Text(verbatim: answer)
                        .multilineTextAlignment(.leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .box(cornerRadius: RequestCardMetrics.optionCornerRadius)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: question))
                .accessibilityValue(Text(verbatim: answer))
                .accessibilityIdentifier("question.review.\(index)")
            }
        }
    }

    private func answerText(_ parts: [String]) -> String {
        parts.isEmpty ? String(localized: "Not answered") : parts.joined(separator: ", ")
    }
}

/// 底部固定區:頁籤與動作,取代輸入框(聊天草稿留在 model 裡,答完回來還在)。
struct QuestionDock: View {
    let requests: AgentRequestsModel
    let card: AgentRequestCard
    /// 嵌在卡片下方(快速回覆 sheet)時不鋪底部列的 `.bar` 背景與水平內距,跟著卡片排版。
    var isEmbedded = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let model = requests.questionCardModel(forRequest: card.id), card.request.question?.terminalOnly != true {
                QuestionDockContent(requests: requests, card: card, model: model, isLarge: dynamicTypeSize.isAccessibilitySize)
            } else if !isEmbedded {
                // 嵌在卡片下方時,卡片本身(`QuestionTerminalOnlyView`)已經說明,不重複同一句。
                Text("Answer this in the terminal.")
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
        .padding(.horizontal, isEmbedded ? 0 : 16)
        .padding(.vertical, isEmbedded ? 0 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { if !isEmbedded { Rectangle().fill(.bar) } }
        .accessibilityIdentifier("question.dock")
    }
}

private struct QuestionDockContent: View {
    let requests: AgentRequestsModel
    let card: AgentRequestCard
    let model: QuestionCardModel
    let isLarge: Bool

    var body: some View {
        let session = model.session
        VStack(alignment: .leading, spacing: 8) {
            notice
            if session.hasReview {
                tabs
            }
            if isLarge {
                VStack(spacing: 8) { actions }
            } else {
                HStack(spacing: 8) { actions }
            }
        }
    }

    @ViewBuilder
    private var notice: some View {
        let session = model.session
        if requests.availability == .offline {
            dockNote(String(localized: "You’re offline. Your answers are kept; reconnect to send."))
        } else if model.failure == .terminalOnly {
            dockNote(String(localized: "Answer this in the terminal."))
        } else if model.failure == .screenChanged {
            dockNote(String(localized: "The screen changed. Look at the latest options."))
        } else if model.failure == .sendFailed {
            dockNote(String(localized: "Couldn’t send. Your answers are kept. Try again."))
        } else if model.failure == .requestChanged {
            dockNote(String(localized: "This request has changed. Look at the latest one."))
        } else if case .rejected(let message)? = model.failure {
            dockNote(message)
        } else if requests.isAnswerUnproven(card.id) {
            dockNote(AnswerAtSourceHint.unprovenText)
        } else if session.isReview, !session.canSendAnswer {
            let numbers = session.unansweredNumbers.map(String.init).joined(separator: ", ")
            dockNote(String(localized: "Not answered yet: \(numbers)"))
        }
    }

    private func dockNote(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.footnote)
            .foregroundStyle(.palette(.inkSecondary))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var tabs: some View {
        let session = model.session
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(0..<session.stepCount, id: \.self) { step in
                    tab(step)
                }
            }
        }
        .accessibilityIdentifier("question.tabs")
    }

    private func tab(_ step: Int) -> some View {
        let session = model.session
        let isReviewTab = step == session.questions.count
        let isAnswered = !isReviewTab && session.isAnswered(step)
        let title = isReviewTab ? String(localized: "Review") : "\(step + 1)"
        return Button {
            model.jump(to: step)
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: title)
                if isAnswered {
                    Image(systemName: "checkmark").font(.caption.weight(.bold))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 44)
            .box(Capsule())
            // 目前這一題加粗的主要文字色邊框:靠外形分辨,不只靠顏色。
            .overlay { if session.step == step { Capsule().strokeBorder(.palette(.ink), lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.palette(.ink))
        .disabled(!model.canEdit)
        .accessibilityLabel(isReviewTab ? Text("Review") : Text("Question \(step + 1)"))
        .accessibilityValue(isAnswered ? Text("Answered") : Text(verbatim: ""))
        .accessibilityAddTraits(session.step == step ? .isSelected : [])
        .accessibilityIdentifier("question.tab.\(step)")
    }

    @ViewBuilder
    private var actions: some View {
        let session = model.session
        if session.isReview || session.showsSendButton {
            dockButton(String(localized: "Send"), id: "send", isProminent: true, isEnabled: model.canSend && session.canSendAnswer) {
                await model.send()
            }
        } else if session.hasReview {
            dockButton(String(localized: "Continue"), id: "continue", isProminent: true, isEnabled: model.canEdit && session.canContinue) {
                model.next()
            }
        }
        if model.offersDiscuss {
            dockButton(String(localized: "Discuss First"), id: "discuss", isProminent: false, isEnabled: model.canSend) {
                await model.discuss(note: nil)
            }
        }
        if model.offersCancel {
            dockButton(
                model.offersDiscuss ? String(localized: "Cancel Question") : String(localized: "Skip"),
                id: "cancel", isProminent: false, isEnabled: model.canSend
            ) {
                await model.cancel()
            }
        }
    }

    private func dockButton(_ title: String, id: String, isProminent: Bool, isEnabled: Bool, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: title)
                if model.isSending, isProminent {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .modifier(DockButtonStyle(isProminent: isProminent))
        .disabled(!isEnabled || model.isSending)
        .accessibilityIdentifier("question.\(id)")
    }
}

/// 提問動作列的按鈕樣式:主要動作用主色填色,其餘是灰色外框。
private struct DockButtonStyle: ViewModifier {
    let isProminent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isProminent {
            content.filledProminentButtonStyle()
        } else {
            content.buttonStyle(.bordered).tint(.palette(.inkSecondary))
        }
    }
}

/// 對話底部:有提問在等就換成提問的頁籤與動作(取代輸入框),否則是輸入列。
struct ConversationBottomBar: View {
    @Bindable var model: ConversationModel
    var conversationHeight: ConversationVisibleHeight

    var body: some View {
        VStack(spacing: 6) {
            if let requests = model.agentRequests {
                OtherAgentsWaitingRow(
                    requests: requests, paneID: model.paneID, label: model.paneLabel,
                    answerElsewhere: { model.sourceNameWithoutAnswer(paneID: $0) }, sourceName: { model.sourceName(paneID: $0) })
            }
            if let requests = model.agentRequests, !model.features.answerAtSource, requests.blocksMessageSending(paneID: model.paneID),
                let card = requests.awaitingQuestionCard(forPane: model.paneID)
            {
                QuestionDock(requests: requests, card: card)
                    .id(card.id)
            } else {
                ComposerBar(model: model, conversationHeight: conversationHeight)
            }
        }
    }
}

/// 對話紀錄裡一次提問的結果:已回答時每題一行,取消與先討論各一行(主機解析好的結構化結果,#1404)。
struct QuestionResultLinesView: View {
    struct Line: Equatable {
        var question: String
        var text: String
    }

    let result: QuestionResult

    var lines: [Line] { Self.lines(for: result) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines.indices, id: \.self) { index in
                row(lines[index])
            }
        }
        .accessibilityIdentifier("conversation.questionResult")
    }

    private func row(_ line: Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "questionmark.bubble")
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                if !line.question.isEmpty {
                    Text(verbatim: line.question)
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                }
                Text(verbatim: line.text)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.ink))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    static func lines(for result: QuestionResult) -> [Line] {
        switch result.outcome {
        case .answered:
            result.answers.map { Line(question: $0.question, text: $0.display) }
        case .declined: [Line(question: "", text: String(localized: "Cancelled"))]
        case .discuss: [Line(question: "", text: String(localized: "Discussed first"))]
        case .unknown: []
        }
    }
}
