import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 註記卡片的版面規則(純值,#1564):輔助使用字級動作直排、卡片限高捲動;其他字級排一列,放不下收進「更多」。
struct YouShouldKnowNoteLayout: Equatable {
    enum Action: Hashable, Sendable {
        case learnMore, knewIt, discuss
    }

    struct Overflow: Equatable {
        var primary: Action
        var menu: [Action]
    }

    static let maximumHeight: CGFloat = 280

    /// 直排的動作(依序);`nil` 是排一列。
    let stacked: [Action]?
    /// 排一列放不下時的分配;直排沒有。
    let overflow: Overflow?
    let scrolls: Bool
    let actions: [Action]

    init(isAccessibilitySize: Bool, offersLearnMore: Bool) {
        let actions = Self.actions(offersLearnMore: offersLearnMore)
        self.actions = actions
        scrolls = isAccessibilitySize
        stacked = isAccessibilitySize ? actions : nil
        overflow = isAccessibilitySize ? nil : Overflow(primary: actions[0], menu: Array(actions.dropFirst()))
    }

    /// 畫面與 VoiceOver 的順序。
    static func actions(offersLearnMore: Bool) -> [Action] {
        offersLearnMore ? [.learnMore, .knewIt, .discuss] : [.knewIt, .discuss]
    }

    static func height(forContent content: CGFloat?) -> CGFloat {
        min(content ?? maximumHeight, maximumHeight)
    }
}

/// 輸入列上方的註記(#37 故事 50):內容層卡片，動作「深入了解」「早就知道」「在聊天中討論」「略過」。
struct YouShouldKnowNoteView: View {
    let note: YouShouldKnowNote
    let model: YouShouldKnowModel
    let conversation: ConversationModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat?

    var body: some View {
        sized
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // 同 slash 選單：不透明的面板(#67 audit)。原本的 `.background.secondary`(#F2F2F7)上
            // tint 文字按鈕(#D91E36)只有 4.49:1;半透明填色則會透出後面捲動中的訊息。
            .panel(RoundedRectangle(cornerRadius: 16))
            // 文字按鈕用 `accent-text`(主色綠在白底上不到 4.5:1,#1560)。
            .tint(.palette(.accentText))
            .accessibilityElement(children: .contain)
            .youShouldKnowConsent(model)
    }

    @ViewBuilder
    private var sized: some View {
        if layout.scrolls {
            ScrollView {
                content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: YouShouldKnowNoteLayout.height(forContent: contentHeight))
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 略過放標題列右上的 ✕,其他動作排成一列：不直排佔掉對話可視區。
            HStack(alignment: .center, spacing: 8) {
                Label {
                    Text(verbatim: note.tag ?? String(localized: "You should know"))
                        .font(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "sparkle")
                }
                .foregroundStyle(.palette(.inkSecondary))
                Spacer(minLength: 0)
                // 主機服務沒有「只略過」的訊息(只有「早就知道」會改 store):不支援就不顯示。
                if model.canPerform(.dismiss) {
                    Button { Task { await model.perform(.dismiss, on: note) } } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.palette(.inkSecondary))
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.isWorking)
                    .accessibilityLabel(Text("Dismiss"))
                    .accessibilityIdentifier("youShouldKnow.dismiss")
                    .padding(.vertical, -12)
                    .padding(.trailing, -12)
                }
            }
            Text(verbatim: note.line)
                .font(.subheadline)
                // AX 字級時輸入列上方高度不夠，不讓註記被壓成一行截字(#249),讓對話讓出空間。
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("youShouldKnow.note")
            if note.kind == .explained, let explanation = note.explanation {
                Text(verbatim: explanation)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
            }
            if let message = model.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
            }
            actionBar
                .font(.subheadline)
                .buttonStyle(.borderless)
                .disabled(model.isWorking)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var layout: YouShouldKnowNoteLayout {
        // 「深入了解」要主機能把 view 換成「已解釋」;沒有就只剩「早就知道」。
        YouShouldKnowNoteLayout(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
            offersLearnMore: note.canLearnMore && model.canPerform(.learnMore))
    }

    @ViewBuilder
    private var actionBar: some View {
        if let stacked = layout.stacked {
            VStack(alignment: .leading, spacing: 4) { buttons(stacked) }
        } else if let overflow = layout.overflow {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { buttons(layout.actions) }
                HStack(spacing: 16) {
                    button(overflow.primary)
                    Menu { buttons(overflow.menu) } label: { HitTarget("More") }
                        .accessibilityIdentifier("youShouldKnow.more")
                }
            }
        }
    }

    private func buttons(_ actions: [YouShouldKnowNoteLayout.Action]) -> some View {
        ForEach(actions, id: \.self) { button($0) }
    }

    @ViewBuilder
    private func button(_ action: YouShouldKnowNoteLayout.Action) -> some View {
        switch action {
        case .learnMore: learnMore
        case .knewIt: knewIt
        case .discuss: discuss
        }
    }

    private var learnMore: some View {
        Button { Task { await model.perform(.learnMore, on: note) } } label: { HitTarget("Learn More") }
            .accessibilityIdentifier("youShouldKnow.learnMore")
    }

    private var knewIt: some View {
        Button { Task { await model.perform(.knewIt, on: note) } } label: {
            HitTarget(note.kind == .explained ? "Got It" : "I Knew That")
        }
        .accessibilityIdentifier("youShouldKnow.knewIt")
    }

    private var discuss: some View {
        Button {
            // 先放進輸入框(不改主機),再當作「早就知道」寫回(行為規格 F17)。
            conversation.insertIntoDraft(note.discussionDraft)
            Task { await model.perform(.knewIt, on: note) }
        } label: {
            HitTarget("Discuss in Chat")
        }
        .accessibilityIdentifier("youShouldKnow.discuss")
    }
}

/// 鍵盤出現、空間不夠時收成一行的註記(#196):收起鍵盤後仍是一行，點了才收起鍵盤、換回完整卡片(含動作)。
struct YouShouldKnowCompactNoteView: View {
    let note: YouShouldKnowNote
    let expand: () -> Void

    var body: some View {
        Button(action: expand) {
            Label {
                Text(verbatim: note.line)
                    .lineLimit(1)
            } icon: {
                Image(systemName: "sparkle")
            }
            .font(.subheadline)
            .foregroundStyle(.palette(.inkSecondary))
            .frame(maxWidth: .infinity, minHeight: ComposerKeyboardLayout.compactHeight, alignment: .leading)
            .padding(.horizontal, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow(cornerRadius: 16))
        // 同完整卡片：內容層、不透明底(#67 audit)。
        .panel(RoundedRectangle(cornerRadius: 16))
        .accessibilityLabel(Text("\(note.tag ?? String(localized: "You should know")): \(note.line)"))
        .accessibilityHint(Text("Shows the whole note."))
        .accessibilityIdentifier("youShouldKnow.compact")
    }
}

extension View {
    /// 第一次對註記動作時的同意(ADR-0002):說明會改哪個檔、以哪個使用者，可在設定撤掉。
    func youShouldKnowConsent(_ model: YouShouldKnowModel) -> some View {
        alert("Update Notes on This Host?", isPresented: Binding(get: { model.pendingConsent != nil }, set: { _ in })) {
            Button("Cancel", role: .cancel) { model.cancelConsent() }
            Button("Allow") { model.acceptConsent() }
                .accessibilityIdentifier("youShouldKnow.allow")
        } message: {
            Text("To mark notes, Purrdr updates Claude Code’s notes on this host. You can undo Purrdr’s changes in Settings.")
        }
    }
}
