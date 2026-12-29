import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// Agent 請求卡的共用外框(#762):權限核准卡與之後的提問卡(#807)都用它;標題在上,內容與動作由呼叫端放。
struct AgentRequestCardFrame<Content: View>: View {
    let title: String
    let symbolName: String
    let identifier: String
    /// 已經結束的卡才有:關掉說明。
    var dismiss: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                header
                if let dismiss {
                    Spacer(minLength: 8)
                    dismissButton(dismiss)
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .floatingGlass(in: RoundedRectangle(cornerRadius: RequestCardMetrics.cornerRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private var header: some View {
        Label {
            Text(verbatim: title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbolName)
                .foregroundStyle(AgentStatus.blocked.tone.style)
        }
        .accessibilityElement(children: .combine)
    }

    /// 點擊範圍 44pt;負的外距讓它不撐高標題列。
    private func dismissButton(_ dismiss: @escaping () -> Void) -> some View {
        Button(action: dismiss) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.palette(.inkSecondary))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -12)
        .padding(.trailing, -12)
        .accessibilityLabel(Text("Dismiss"))
        .accessibilityIdentifier("\(identifier).dismiss")
    }
}

/// 結束的說明在畫面上顯示一段時間後自動消失(`AgentRequestsModel.dismissAfterShown`);app 不在前景時不計時。
private struct EndedCardExpiry: ViewModifier {
    let model: AgentRequestsModel
    let card: AgentRequestCard
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled

    /// VoiceOver 開著時由使用者自己關:念到之前就消失等於沒說。
    private var expires: Bool { card.isSettled && scenePhase == .active && !isVoiceOverEnabled }

    func body(content: Content) -> some View {
        content.task(id: expires) {
            guard expires else { return }
            await model.dismissAfterShown(card.id)
        }
    }
}

extension View {
    func endedCardExpiry(model: AgentRequestsModel, card: AgentRequestCard) -> some View {
        modifier(EndedCardExpiry(model: model, card: card))
    }

    /// 請求卡上的文字輸入框(拒絕理由、自訂答案):輸入欄底加邊線,深色時才和卡片分得出來。
    func requestField() -> some View {
        field(RoundedRectangle(cornerRadius: RequestCardMetrics.optionCornerRadius))
    }
}

/// 請求卡上的一個動作(一列一個,和「需要你」卡的選項同尺寸)。
struct AgentRequestActionRow: View {
    let title: String
    /// 主機給的選項說明;沒有就只有標題。
    var detail: String?
    let isSending: Bool
    let isDisabled: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .multilineTextAlignment(.leading)
                    if let detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .font(.footnote)
                            .foregroundStyle(.palette(.inkSecondary))
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                if isSending {
                    ProgressView().controlSize(.small)
                }
            }
            .foregroundStyle(.palette(.ink))
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: RequestCardMetrics.optionHeight, alignment: .leading)
            .box(cornerRadius: RequestCardMetrics.optionCornerRadius)
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow(cornerRadius: RequestCardMetrics.optionCornerRadius))
        .disabled(isDisabled)
        .accessibilityValue(isSending ? Text("Sending") : Text(verbatim: ""))
        .accessibilityIdentifier(identifier)
    }
}

/// 一則說明文字(結束後的結果、離線提示)。
struct AgentRequestNote: View {
    let text: String
    let identifier: String

    var body: some View {
        Text(verbatim: text)
            .font(.subheadline)
            .foregroundStyle(.palette(.inkSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }
}

/// 卡片內容要小心的提醒:警示圖示加一句話,VoiceOver 念成一個元素。
struct AgentRequestWarning: View {
    let text: String
    let identifier: String

    var body: some View {
        RelayWarningLabel {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

/// 手機核准卡:要批准的是什麼、允許一次、拒絕與 Claude 的選項。只看請求內容與能力,不看是哪種 Agent。
struct PermissionApprovalCard: View {
    let model: AgentRequestsModel
    let card: AgentRequestCard
    /// 退到「到終端機回答」時提供整合入口(#949);沒給就不顯示。
    var conversation: ConversationModel?
    /// 這張請求不能在這裡答時的來源顯示名稱:只顯示內容與去哪裡答,不給動作。
    var answerElsewhere: String?
    /// 其他對話來源的顯示名稱;herdr 的聊天是 `nil`。
    var sourceName: String?
    @State private var sendingChoice: PermissionChoice?
    @State private var showsFullText = false
    @State private var isTerminalOnly = false
    /// 「拒絕並說明」:說明欄展開與輸入的文字(#900);送出前的機密偵測與送出後的提示。
    @State private var reasonNotice: String?
    /// 送出失敗(連線問題等)的提示;下一次送出前清掉。
    @State private var failureNotice: String?

    var body: some View {
        if let permission = card.request.permission {
            AgentRequestCardFrame(
                title: title(permission), symbolName: "exclamationmark.circle.fill", identifier: "approval.card",
                dismiss: card.isAwaiting ? nil : { model.dismiss(card.id) }
            ) {
                let restriction = model.restriction(permission, source: card.request.source)
                if card.isAwaiting {
                    ForEach(restriction.reasons, id: \.self) { reason in
                        AgentRequestWarning(text: ApprovalText.notice(for: reason), identifier: "approval.warning")
                    }
                    if restriction.reasons.contains(.hostOutdated), let link = model.hostSettingsURL {
                        hostServiceUpdateLink(link, identifier: "approval.warning.updateLink")
                    }
                }
                details(permission)
                if card.isAwaiting {
                    if let answerElsewhere {
                        AgentRequestNote(text: AnswerAtSourceHint.text(name: answerElsewhere), identifier: "approval.answerAtSource")
                    } else {
                        if model.isAnswerUnproven(card.id) {
                            AgentRequestNote(text: AnswerAtSourceHint.unprovenText, identifier: "approval.unproven")
                        }
                        if !restriction.withholdsApproval, ApprovalText.mayHideChanges(permission, source: card.request.source) {
                            AgentRequestNote(text: checkFirstText, identifier: "approval.checkAtSource")
                        }
                        actions(permission, restriction: restriction)
                    }
                } else if let resolution = card.resolution, let text = ApprovalResolutionText.text(for: resolution, at: sourceName) {
                    AgentRequestNote(text: text, identifier: "approval.resolution")
                }
            }
            .endedCardExpiry(model: model, card: card)
        }
    }

    private func title(_ permission: HostServiceProtocol.PermissionContent) -> String {
        guard card.isAwaiting else { return String(localized: "Approval") }
        return String(localized: "Allow “\(permission.toolName)”?")
    }

    /// 看不到要改什麼時的提醒:其他對話來源到那個 app 看,其餘到主機上看。
    private var checkFirstText: String {
        guard card.request.source == .agentSource else {
            return String(localized: "You can only see the file path here. Check the changes on the host before allowing.")
        }
        let place = sourceName ?? String(localized: "the app for this chat")
        return String(localized: "If you can’t see what will change here, check it in \(place) before allowing.")
    }

    /// 打到一半的回答放在 model,和請求識別碼綁在一起(`PermissionAnswerDraft`)。
    private var draft: PermissionAnswerDraft { model.permissionDraft(for: card) }

    private func binding<Value>(_ keyPath: WritableKeyPath<PermissionAnswerDraft, Value>) -> Binding<Value> {
        Binding(
            get: { draft[keyPath: keyPath] },
            set: {
                var changed = draft
                changed[keyPath: keyPath] = $0
                model.savePermissionDraft(changed, for: card)
            })
    }

    private func isWriting(_ writing: PermissionAnswerDraft.Writing) -> Binding<Bool> {
        let current = binding(\.writing)
        return Binding(get: { current.wrappedValue == writing }, set: { current.wrappedValue = $0 ? writing : nil })
    }

    @ViewBuilder
    private func details(_ permission: HostServiceProtocol.PermissionContent) -> some View {
        let preview = ApprovalText.preview(of: permission)
        // 預覽被截短時,其他對話來源沒有別處能看全文:同一個框改成換行顯示完整內容。
        let full = ApprovalText.fullText(of: permission, source: card.request.source)
        if !preview.isEmpty {
            Group {
                if showsFullText, let full {
                    Text(verbatim: full)
                        .font(.purrdr(.codeBlock))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                } else {
                    ScrollView(.horizontal) {
                        Text(verbatim: preview)
                            .font(.purrdr(.codeBlock))
                            .fixedSize()
                            .textSelection(.enabled)
                            .padding(8)
                    }
                }
            }
            .box(cornerRadius: 8)
            .accessibilityIdentifier("approval.input")
        }
        if full != nil {
            Button(showsFullText ? LocalizedStringKey("Hide Full Text") : LocalizedStringKey("Show Full Text")) {
                showsFullText.toggle()
            }
            .font(.footnote)
            .foregroundStyle(.palette(.accentText))
            .frame(minHeight: 44)
            .accessibilityIdentifier("approval.fullText")
        }
        ForEach(ApprovalText.screenDetails(of: permission), id: \.kind) { detail in
            screenDetail(detail)
        }
        // Codex 的 shell 指令帶工作資料夾:讓人知道指令會在哪裡跑。
        if let folder = ApprovalText.workingFolder(of: permission) {
            Text("In \(folder)")
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .textSelection(.enabled)
                .accessibilityIdentifier("approval.workingFolder")
        }
    }

    /// 畫面來源的一段核准內容:內容用等寬字、保留換行與縮排、整段換行顯示(不必左右捲才看得到)。
    @ViewBuilder
    private func screenDetail(_ detail: ApprovalText.ScreenDetail) -> some View {
        let identifier = "approval.screen.\(detail.kind.rawValue)"
        if detail.kind == .content {
            Text(verbatim: detail.text)
                .font(.purrdr(.codeBlock))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(8)
                .box(cornerRadius: 8)
                .accessibilityIdentifier(identifier)
        } else {
            Text(verbatim: detail.text)
                .font(detail.kind == .question ? .subheadline : .footnote)
                .foregroundStyle(.palette(detail.kind == .question ? .ink : .inkSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier(identifier)
        }
    }

    @ViewBuilder
    private func actions(_ permission: HostServiceProtocol.PermissionContent, restriction: ApprovalRestriction) -> some View {
        let availability = model.availability
        switch availability {
        case .offline:
            AgentRequestNote(text: String(localized: "You’re offline. Reconnect to answer."), identifier: "approval.offline")
        case .readOnly, .unsupported:
            // 唯讀的說明只在頂部橫幅(同一資訊只出現一處);沒有答的動作。
            EmptyView()
        case .canAnswer:
            VStack(spacing: RequestCardMetrics.optionSpacing) {
                if isTerminalOnly {
                    AgentRequestNote(text: String(localized: "Answer this in the terminal."), identifier: "approval.terminalOnly")
                    if let conversation {
                        TerminalAnswerIntegrationOffer(model: conversation)
                    }
                }
                if restriction.withholdsApproval {
                    AgentRequestNote(text: String(localized: "Allowing is turned off for this request."), identifier: "approval.withheld")
                }
                if permission.showsFixedDecisions(source: card.request.source) {
                    if restriction.showsAllowOnce {
                        row(
                            String(localized: "Allow Once"), detail: permission.fixedOption(.allow, source: card.request.source)?.description,
                            choice: .allowOnce, identifier: "approval.allowOnce")
                    }
                    row(
                        String(localized: "Deny"), detail: permission.fixedOption(.deny, source: card.request.source)?.description,
                        choice: .deny, identifier: "approval.deny")
                    if model.supportsDenyReason {
                        denyWithReason
                    } else if model.showsDenyReasonUpdateHint {
                        AgentRequestNote(
                            text: String(localized: "Update the host service to explain why you’re denying."), identifier: "approval.denyReason.updateHint")
                        if let link = model.denyReasonUpdateLink {
                            hostServiceUpdateLink(link, identifier: "approval.denyReason.updateLink")
                        }
                    }
                }
                if let failureNotice {
                    AgentRequestNote(text: failureNotice, identifier: "approval.failure")
                }
                ForEach(restriction.listedOptions, id: \.index) { item in
                    option(item)
                }
            }
        }
    }

    /// 接到這台主機的詳細頁(主機服務區塊,有新版時有更新說明)。
    private func hostServiceUpdateLink(_ link: URL, identifier: String) -> some View {
        Link(String(localized: "How to Update the Host Service"), destination: link)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier(identifier)
    }

    /// 拒絕並說明:點開出現說明欄,寫完送出;Agent 看到說明後會照著調整。
    @ViewBuilder
    private var denyWithReason: some View {
        NoteEntry(
            isWriting: isWriting(.denyReason), text: binding(\.reason), notice: reasonNotice, isBusy: isBusy, isSending: sendingChoice != nil,
            startTitle: String(localized: "Deny with Note…"), sendTitle: String(localized: "Deny with Note"),
            identifiers: .init(start: "approval.denyWithReason", field: "approval.reason.field", send: "approval.reason.send")
        ) {
            submit(.denyWithReason(draft.reason))
        }
    }

    /// 畫面來源、選了之後還能輸入文字的選項(`accepts_text`):點了展開文字欄,送出時帶文字。
    /// 主機不收文字(沒有 `deny_reason`)時只當一般選項,點了直接選。
    @ViewBuilder
    private func option(_ option: HostServiceProtocol.PermissionOption) -> some View {
        let title = ApprovalText.optionTitle(option)
        let identifier = "approval.option.\(option.index)"
        if option.acceptsText == true, model.supportsDenyReason {
            NoteEntry(
                isWriting: isWriting(.option(option.index)),
                text: binding(\.optionNote), notice: draft.writing == .option(option.index) ? reasonNotice : nil, isBusy: isBusy,
                isSending: sendingChoice == .optionWithText(option.index, draft.optionNote),
                detail: option.description, startTitle: title + "…", sendTitle: title,
                identifiers: .init(start: identifier, field: identifier + ".field", send: identifier + ".send")
            ) {
                submit(.optionWithText(option.index, draft.optionNote))
            }
        } else {
            row(title, detail: option.description, choice: .option(option.index), identifier: identifier)
        }
    }

    private func row(_ title: String, detail: String? = nil, choice: PermissionChoice, identifier: String) -> some View {
        AgentRequestActionRow(title: title, detail: detail, isSending: sendingChoice == choice, isDisabled: isBusy, identifier: identifier) {
            submit(choice)
        }
    }

    /// 回答送出中,或這張卡剛換上來還不收回答。
    private var isBusy: Bool { sendingChoice != nil || model.isAnswerHeld(card.id) }

    /// 所有回答共用的送出與回饋。卡片自己會因請求結束、離線或唯讀改變(`.ended`、`.blocked`),不需另外提示。
    private func submit(_ choice: PermissionChoice) {
        Task {
            sendingChoice = choice
            reasonNotice = nil
            failureNotice = nil
            let outcome = await model.answer(choice, forPane: card.request.paneId, requestID: card.id)
            sendingChoice = nil
            isTerminalOnly = outcome == .terminalOnly
            switch outcome {
            case .secretDetected:
                reasonNotice = card.request.source == .agentSource
                    ? String(localized: "This note looks like it has a password or key. Remove it, then send again.")
                    : String(localized: "This note looks like it has a password or key. Remove it, or tap Deny.")
            case .reasonTooLong:
                reasonNotice = String(localized: "Your note is too long. Keep it under 2,000 characters, then send again.")
            case .screenChanged:
                failureNotice = String(localized: "The screen changed. Look at the latest options.")
            case .failed:
                failureNotice = String(localized: "Couldn’t send your answer. Try again.")
            case .requestChanged:
                failureNotice = String(localized: "This request has changed. Look at the latest one.")
            case .rejected(let message):
                failureNotice = message
            // 收起的選項畫面上沒有按鈕,卡片上的提醒已經說明。
            case .sent, .sentReasonNotDelivered, .approvalWithheld, .tooSoon, .blocked, .ended, .terminalOnly, .timedOut, .unconfirmed, .answeredElsewhere:
                break
            }
        }
    }

}

/// 核准卡結束後的說明文字(`approval.resolution` 的內容;獨立出來讓測試守住每種結果的字)。
/// 來不及、逾時與無法確認時請使用者看畫面或終端機(不自動重送)。已回答與沒人回答就不再等的卡片直接收掉、沒有說明(`nil`)。
package enum ApprovalResolutionText {
    package static func text(for resolution: AgentRequestResolution, at place: String? = nil) -> String? {
        switch resolution {
        case .answered, .answeredOnTerminal, .gone: nil
        case .deniedReasonNotDelivered: String(localized: "Denied, but your note didn’t reach the agent.")
        case .permissionAnsweredElsewhere(let option?) where !option.isEmpty: String(localized: "Already answered on the host: \(option)")
        case .answeredElsewhere, .permissionAnsweredElsewhere: String(localized: "Already answered on the host.")
        case .timedOut: timedOut(at: place)
        case .answerMissed: String(localized: "The agent isn’t waiting for this anymore.")
        case .unconfirmed: unconfirmed(at: place)
        }
    }
}

extension ApprovalResolutionText {
    /// `place` 是其他對話來源的顯示名稱;herdr 的聊天是 `nil`(到終端機看)。
    static func timedOut(at place: String?) -> String {
        guard let place else { return String(localized: "Timed out. Check the terminal to see what happened.") }
        return String(localized: "Timed out. Check \(place) to see what happened.")
    }

    static func unconfirmed(at place: String?) -> String {
        guard let place else { return String(localized: "Couldn’t confirm the answer. Check the terminal.") }
        return String(localized: "Couldn’t confirm the answer. Check it in \(place).")
    }
}

/// 前景時訂閱這台主機的 Agent 請求(`run` 本身防重複:同一台主機只有一條訂閱)。
struct AgentRequestsRunning: ViewModifier {
    let requests: AgentRequestsModel?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlEnabled

    func body(content: Content) -> some View {
        content.onChange(of: isVoiceOverEnabled || isSwitchControlEnabled, initial: true) { _, isActive in
            requests?.setAssistiveControlActive(isActive)
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await requests?.run()
        }
    }
}

/// 輸入列上方的「另有 N 個 Agent 等你」(#893):同主機其他 Agent 有待回答的核准或提問時才出現,點開就地回答。
struct OtherAgentsWaitingRow: View {
    let requests: AgentRequestsModel
    let paneID: String
    /// 其他 Pane 在聊天列上的名稱(卡片上方標示是哪個 Agent)。
    let label: (String) -> String
    let answerElsewhere: (String) -> String?
    let sourceName: (String) -> String?
    @Environment(\.hidesOtherAgentsWaiting) private var hidden
    @State private var isPresented = false

    var body: some View {
        let count = requests.otherAwaitingCount(excludingPane: paneID)
        if count > 0, !hidden {
            Button {
                isPresented = true
            } label: {
                Label {
                    Text("Agents waiting for you: \(count) more")
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(AgentStatus.blocked.tone.style)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .floatingGlass(in: Capsule())
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("conversation.otherAgentsWaiting")
            .sheet(isPresented: $isPresented) {
                OtherAgentsWaitingSheet(requests: requests, paneID: paneID, label: label, answerElsewhere: answerElsewhere, sourceName: sourceName)
                    .interruptionTask()
            }
        }
    }
}

/// 其他 Agent 等你回答的卡片,就地回答;全部答完自動收起。
struct OtherAgentsWaitingSheet: View {
    let requests: AgentRequestsModel
    let paneID: String
    let label: (String) -> String
    let answerElsewhere: (String) -> String?
    let sourceName: (String) -> String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let cards = requests.otherAwaitingCards(excludingPane: paneID)
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(cards) { card in
                        VStack(alignment: .leading, spacing: 6) {
                            // 多張卡時要看得出是哪個 Agent(workspace · Tab,與聊天列同一個名稱規則)。
                            Text(verbatim: label(card.request.paneId))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.palette(.inkSecondary))
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("conversation.otherAgentsWaiting.label")
                            let elsewhere = answerElsewhere(card.request.paneId)
                            let source = sourceName(card.request.paneId)
                            if card.request.question != nil {
                                QuestionCard(requests: requests, card: card, answerElsewhere: elsewhere, sourceName: source)
                                // 題號分頁與送出鈕在 dock;聊天畫面由底部列畫,sheet 要在卡片下方自己放同一個。
                                if elsewhere == nil {
                                    QuestionDock(requests: requests, card: card, isEmbedded: true)
                                }
                            } else {
                                PermissionApprovalCard(model: requests, card: card, answerElsewhere: elsewhere, sourceName: source)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Waiting for You")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("conversation.otherAgentsWaiting.done")
                }
            }
            .onChange(of: cards.isEmpty) { _, isEmpty in
                if isEmpty { dismiss() }
            }
        }
        .appSheet(detents: [.medium, .large])
        .accessibilityIdentifier("conversation.otherAgentsWaiting.sheet")
    }
}


/// 「點開寫一段文字再送出」的共用元件:拒絕並說明與能輸入文字的選項(`accepts_text`)都用它。
private struct NoteEntry: View {
    struct Identifiers {
        var start: String
        var field: String
        var send: String
    }

    @Binding var isWriting: Bool
    @Binding var text: String
    let notice: String?
    let isBusy: Bool
    let isSending: Bool
    var detail: String?
    let startTitle: String
    let sendTitle: String
    let identifiers: Identifiers
    let send: () -> Void

    var body: some View {
        if isWriting {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Tell the agent what to do instead", text: $text, axis: .vertical)
                    .lineLimit(2...5)
                    .inputFieldTint()
                    .padding(10)
                    .requestField()
                    .accessibilityIdentifier(identifiers.field)
                if let notice {
                    AgentRequestNote(text: notice, identifier: "approval.reason.notice")
                }
                AgentRequestActionRow(
                    title: sendTitle, isSending: isSending, isDisabled: isBusy || text.isEmpty, identifier: identifiers.send, action: send)
            }
        } else {
            AgentRequestActionRow(title: startTitle, detail: detail, isSending: false, isDisabled: isBusy, identifier: identifiers.start) {
                isWriting = true
            }
        }
    }
}
