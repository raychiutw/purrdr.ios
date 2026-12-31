import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 對話目前的可見高度(#196):`ConversationView` 從捲動量測寫入，只有輸入列讀。
@MainActor @Observable
final class ConversationVisibleHeight {
    /// 沒有訊息列表(載入中、空白)時是 `nil`。
    private(set) var value: Double?
    /// 輸入列上方元素的顯示方式改了幾次：列表據此通知捲動決策者(跟隨最新時會貼回底部)。
    private(set) var arrangementRevision = 0

    func arrangementChanged() { arrangementRevision += 1 }

    /// 值沒變就不寫，不讓讀它的輸入列重畫。
    func update(_ height: Double?) {
        if value != height { value = height }
    }
}

/// 輸入列(行為規格 F6.1;HIG 20.6;兩態 #382)。
///
/// - 功能層：放在 `safeAreaBar`,玻璃材質只用 regular 並包在 `GlassEffectContainer`(建議卡與輸入卡片同一個容器)。
/// - 兩態(`ComposerForm`,#512):收合(一行放得下、沒有換行、沒有附件;聚焦不影響)是一列 +、輸入、送出;需要第二行、有換行或有附件才展開成兩列，
///   上方輸入、下方 +、模型膠囊、送出(`ComposerCardLayout`:同一個輸入框換位置，不重建、不失去焦點)。
/// - 輸入框最多 5 行(`ComposerSizing`,且不超過鍵盤上方可用高度的 40%),超過在框內捲動。沒有收鍵盤鈕與展開鈕:
///   收鍵盤靠對話往下拖曳與點空白處(`ConversationView`)。
/// - 送出鈕是唯一 tinted 主要動作(44pt),送出中顯示轉圈。「+」與送出都 ≥ 44pt;離線時「+」停用外觀、點了說明。
/// - agent 工作中時，玻璃卡片最上面是工作中膠囊(#220,`StopBar`,不含停止鈕);輸入框內動作鈕依 `ComposerActionMode`:
///   工作中且沒有可送的內容是停止(`ComposerStopButton`),有文字或附件變送出,清空回停止(#1366)。
/// - 自訂回答(#120):點問題卡的「Type something.」後輸入框取得焦點、提示改成打回答，上方有可取消的說明;
///   這時不能附圖。打過字之後清空輸入框也會取消(#127,`ConversationModel`)。
/// - 鍵盤出現時 You should know 註記與建議提示詞依 `ComposerKeyboardLayout` 收成一行或暫時拿掉，對話至少留最小可見高度(#196)。
struct ComposerBar: View {
    @Bindable var model: ConversationModel
    /// 對話目前的可見高度(`ConversationView` 從捲動量測回報)。
    var conversationHeight: ConversationVisibleHeight
    @State private var isFocused = false
    /// 輸入列形態(#512):只看草稿需要的行數、換行與附件，不看聚焦;收回要有遲滯，所以記著目前的形態。
    @State private var form = ComposerForm.collapsed
    @State private var lineMeasure = ComposerLineMeasure.empty
    /// 鍵盤上方可用高度(輸入框量到後回報;變了要重新量輸入框高度)。
    @State private var availableHeight: CGFloat?
    @State private var isDropTargeted = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 內文一行的高度(最小對話可見高度用)。
    @ScaledMetric(relativeTo: .body) private var bodyLineHeight = 22.0
    /// 鍵盤出現時註記與建議提示詞的顯示方式(#196)。
    @State private var arrangement = ComposerAccessoryArrangement.full
    @State private var noteHeights = ComposerAccessoryHeights(full: nil)
    @State private var suggestionHeights = ComposerAccessoryHeights(full: nil)
    /// 停止列一開始只有停止鈕一行，完整高度先以一行估(量到結果再更新)。
    @State private var stopBarHeights = ComposerAccessoryHeights(full: ComposerKeyboardLayout.compactHeight)

    /// 讓位規則的輸入;變了就重新決定顯示方式。
    private struct ArrangementInput: Equatable {
        var keyboardShown: Bool
        var conversationHeight: Double?
        var note: ComposerAccessoryHeights?
        var suggestion: ComposerAccessoryHeights?
        var stopBar: ComposerAccessoryHeights?
        var minimum: Double
    }

    private struct NotesKey: Equatable {
        var active: Bool
        var notes: ObjectIdentifier?
    }

    var body: some View {
        // 唯讀裝置(#60):沒有輸入框與送出鈕;說明只在頂部浮動橫幅出現一次(#348),輸入列不重複。
        // 這裡讀 `model.isReadOnly` 而不是橫幅:離線時橫幅是「離線」,但輸入列仍然不能送。
        if model.features.composer {
            composer
                .onChange(of: model.composerFocusRequest) { _, _ in
                    // 引用 Agent 的話後(#894):叫出鍵盤,使用者接著打字。
                    isFocused = true
                }
                // confirmationDialog:anchor 送出鈕在輸入列(safeAreaBar)裡,對話框掛在輸入列上(掛在畫面上層按了不會執行)
                .confirmationDialog(
                    "Use mobile data?", isPresented: cellularWarningShown, titleVisibility: .visible
                ) {
                    // dialogTask:exempt confirmCellularUpload 不 guard 提醒狀態(cellularUploadWarning),自己設 cellularConfirmed 後照常送出(#1002) test:confirmAfterDialogDismissedStillSends
                    Button("Send Anyway") { Task { await model.confirmCellularUpload() } }
                    Button("Cancel", role: .cancel) { model.dismissCellularWarning() }
                } message: {
                    Text("Sending this video uses about \(ByteCountFormatter.string(fromByteCount: Int64(model.cellularUploadWarning ?? 0), countStyle: .file)) of mobile data.")
                }
                .onChange(of: model.lastSlashInsertion) { _, insertion in
                    // 選定後念出插入了哪個指令(文中選定時輸入框其他文字不變，光看朗讀不知道插了什麼,#230)。
                    guard let insertion else { return }
                    AccessibilityNotification.Announcement(String(localized: "Inserted /\(insertion.name)")).post()
                }
        } else if model.showsStopBar || model.sendLock != nil {
            // 不能送的對話(其他來源):停止,加上為什麼不能送。
            VStack(spacing: ComposerKeyboardLayout.spacing) {
                if model.showsStopBar { StopBar(model: model, isCompact: false) }
                if let lock = model.sendLock { SendLockHint(lock: lock) }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private var composer: some View {
        // 間距與讓位規則估算高度用的是同一個常數。
        VStack(spacing: ComposerKeyboardLayout.spacing) {
            if model.slash.isVisible {
                SlashMenuView(menu: model.slash)
            }
            if model.isShellMode {
                ShellModeHint()
            }
            // 開始打字後輸入框的提示就看不到了,由這張卡接著說明。
            if let group = model.groupPost, !model.draft.isEmpty {
                GroupPostHint(group: group)
            }
            if model.sendsAsDenyReason || model.holdsUnconfirmedDenyReason {
                DenyReasonHint(isHeld: model.holdsUnconfirmedDenyReason) { model.cancelDenyReason() }
            }
            if let notice = model.notice {
                SendNoticeView(notice: notice) { model.dismissNotice() }
            }
            if let fileName = model.loadingFileName {
                FileUploadProgressView(fileName: fileName)
            }
            if let progress = model.uploadProgress {
                UploadProgressView(progress: progress) { model.cancelUpload() }
            }
            if let preparation = model.videoPreparation {
                VideoPreparationView(preparation: preparation) { model.cancelVideoPreparation() }
            }
            // 「You should know」:只顯示這個輸入框要送往的 session 的那則(#23)。
            // slash 選單開著時先收起：鍵盤、選單、註記同時在時，AX 字級下註記卡片被擠到截字(#35)。
            if let note = model.note, let notes = model.youShouldKnow, showsNote {
                switch arrangement.note {
                case .full:
                    YouShouldKnowNoteView(note: note, model: notes, conversation: model)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { noteHeights.full = $0 }
                case .compact:
                    // 點了收起鍵盤、完整卡片(含動作)回來。
                    YouShouldKnowCompactNoteView(note: note) { expandAccessories() }
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { noteHeights.compact = $0 }
                case .hidden:
                    // 只在鍵盤出現時：失焦時換回一行(`ComposerKeyboardLayout`)。
                    EmptyView()
                }
            }
            if !model.attachments.isEmpty {
                AttachmentStrip(model: model)
            }
            // 上下版面(#187):一張玻璃卡片，整寬輸入框在上、按鈕列在下;卡片內的按鈕不再疊玻璃。
            // 工作中膠囊(原型 purrdr-screens 定案版):輸入卡片上方置中，不在卡片裡。
            if model.showsStopBar {
                let isCompact = arrangement.stopBar == .compact
                StopBar(model: model, isCompact: isCompact)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { height in
                        if isCompact { stopBarHeights.compact = height } else { stopBarHeights.full = height }
                    }
            }
            // 建議卡與輸入卡片同一個 GlassEffectContainer(#382):間距 8pt,玻璃一起取樣、一起讓位。
            GlassEffectContainer(spacing: ComposerKeyboardLayout.spacing) {
                VStack(spacing: ComposerKeyboardLayout.spacing) {
                    // Claude Code 的建議提示詞(#123):輸入框空白、沒有問題在等也不在工作時才有(#240),點了填入並聚焦，不送出。
                    if case .suggestion(let suggestion) = model.topAccessory, shownArrangement.suggestion != .hidden {
                        let isCompact = shownArrangement.suggestion == .compact
                        PromptSuggestionView(suggestion: suggestion, isCompact: isCompact) { acceptSuggestion() }
                            .onGeometryChange(for: Double.self) { $0.size.height } action: { height in
                                if isCompact { suggestionHeights.compact = height } else { suggestionHeights.full = height }
                            }
                    }
                    // 「需要你」的問題卡在對話列表裡(#680),不在輸入列上方。
                    // 卡片比內容各寬 4pt(離邊緣 12pt),輸入框更寬(#512)。
                    card
                        .padding(.horizontal, ComposerCardLayout.horizontalMargin - ComposerCardLayout.contentMargin)
                }
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .onChange(of: formInput, initial: true) { _, input in
            let next = ComposerForm.resolve(
                measure: input.measure, hasNewline: input.hasNewline, hasAttachments: input.hasAttachments, current: form)
            if next != form { form = next }
        }
        .onChange(of: arrangementInput, initial: true) { _, input in
            let next = ComposerKeyboardLayout.arrangement(
                keyboardShown: input.keyboardShown, conversationHeight: input.conversationHeight, current: arrangement,
                note: input.note, suggestion: input.suggestion, stopBar: input.stopBar, minimumConversationHeight: input.minimum)
            guard next != arrangement else { return }
            arrangement = next
            conversationHeight.arrangementChanged()
        }
        // 換了註記、建議或字級：量過的高度不再準。
        .onChange(of: model.note?.line) { noteHeights = ComposerAccessoryHeights(full: nil) }
        .onChange(of: model.suggestion) { suggestionHeights = ComposerAccessoryHeights(full: nil) }
        .onChange(of: dynamicTypeSize) {
            noteHeights = ComposerAccessoryHeights(full: nil)
            suggestionHeights = ComposerAccessoryHeights(full: nil)
            stopBarHeights = ComposerAccessoryHeights(full: ComposerKeyboardLayout.compactHeight)
        }
        // 對話可見且在前景時讀註記;與列表共用同一個讀取迴圈(列表被蓋住時它不再看)。
        .task(id: NotesKey(active: scenePhase == .active, notes: model.youShouldKnow.map(ObjectIdentifier.init))) {
            guard scenePhase == .active else { return }
            await model.youShouldKnow?.liveUpdates.attach()
        }
    }

    /// 輸入卡片:收合一列、展開兩列(`ComposerCardLayout`),同一個輸入框，聚焦不會因換版而丟失。
    private var card: some View {
        ComposerCardLayout(form: form) {
            if model.canAttachImages {
                AttachButton(model: model)
                    .composerCardRole(.attach)
            }
            editor
                .composerCardRole(.editor)
            if form.showsModelCapsule && model.showsModelCapsule {
                ModelCapsule(model: model)
                    .composerCardRole(.model)
            }
            Group {
                switch model.composerActionMode {
                case .stop: ComposerStopButton(model: model)
                case .send: ComposerSendButton(model: model, identifier: "composer.send", action: send)
                }
            }
            .composerCardRole(.send)
        }
        .floatingGlass(in: RoundedRectangle(cornerRadius: Self.cardCornerRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.card")
        .onDrop(of: ComposerDrop.types, isTargeted: $isDropTargeted) { ComposerDrop.handle($0, into: model) }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Self.cardCornerRadius)
                    .strokeBorder(.palette(.inkSecondary), style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .overlay { Text("Drop to Attach").font(.headline).foregroundStyle(.palette(.inkSecondary)) }
                    .background(.palette(.accentWash), in: RoundedRectangle(cornerRadius: Self.cardCornerRadius))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            // 聚焦時中性邊框(F6.1);主色只留給送出鈕(HIG CO-4,#236)。
            RoundedRectangle(cornerRadius: Self.cardCornerRadius)
                .strokeBorder(isFocused ? AnyShapeStyle(.palette(.separator)) : AnyShapeStyle(.clear), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private struct FormInput: Equatable {
        var measure: ComposerLineMeasure
        var hasNewline: Bool
        var hasAttachments: Bool
    }

    private var formInput: FormInput {
        FormInput(
            measure: lineMeasure, hasNewline: ComposerForm.draftHasNewline(model.draft),
            hasAttachments: !model.attachments.isEmpty)
    }

    /// 「+」在收合的一列裡佔位的話，輸入框比展開時窄;量測以收合時的寬度為準。
    private var measureWidthReduction: CGFloat {
        guard form == .expanded else { return 0 }
        return ComposerCardLayout.collapsedWidthReduction(hasAttach: model.canAttachImages)
    }

    /// 點一行的註記：收起鍵盤，註記與建議提示詞完整顯示(鍵盤收起時規則不會自己換回完整卡片)。
    private func expandAccessories() {
        isFocused = false
        guard arrangement != .full else { return }
        arrangement = .full
        conversationHeight.arrangementChanged()
    }

    /// slash 選單開著時註記收起。
    private var showsNote: Bool { model.note != nil && model.youShouldKnow != nil && !model.slash.isVisible }

    /// 實際顯示的方式：完整的註記與建議卡不同時出現(註記優先)。
    private var shownArrangement: ComposerAccessoryArrangement { arrangement.sharingTopSlot(hasNote: showsNote) }

    private var arrangementInput: ArrangementInput {
        var showsSuggestion = false
        if case .suggestion = model.topAccessory, shownArrangement.suggestion != .hidden { showsSuggestion = true }
        return ArrangementInput(
            // 聚焦時才有鍵盤;實體鍵盤只有快捷列，對話夠高，規則自然完整顯示。
            // 只在聚焦時讀對話高度：沒聚焦時不必讓位，也不讓輸入列隨每次捲動量測重畫(載入、大量輸出時
            // 列表會被捲到內容之外，`ConversationUITests` 的載入與大量輸出案例)。
            keyboardShown: isFocused, conversationHeight: isFocused ? conversationHeight.value : nil,
            note: showsNote ? noteHeights : nil, suggestion: showsSuggestion ? suggestionHeights : nil,
            stopBar: model.showsStopBar ? stopBarHeights : nil,
            minimum: ComposerKeyboardLayout.minimumConversationHeight(bodyLineHeight: bodyLineHeight))
    }

    // MARK: - 輸入框

    private var editor: some View {
        ComposerTextEditor(
            text: $model.draft, isFocused: $isFocused, availableHeight: $availableHeight,
            options: ComposerEditorOptions(
                placeholder: placeholder, canSend: model.canSend,
                slashKey: { model.slash.handle($0) },
                tabKey: acceptSuggestion,
                inlineSlashNames: model.inlineSlashNames,
                onComposingChange: { model.isComposingDraft = $0 },
                caret: model.knownDraftCaret,
                onCaretChange: { model.updateDraftCaret($1, in: $0) },
                pasteAction: { [model] in ComposerPasteHandler.action(for: model) },
                onPasteImages: { [model] in ComposerPasteHandler.attachPasteboardImages(to: model) },
                onSend: send,
                isCollapsedLayout: form == .collapsed,
                measureWidthReduction: measureWidthReduction,
                onLineMeasure: { if lineMeasure != $0 { lineMeasure = $0 } }
            )
        )
        .overlay(alignment: .topLeading) {
            if let hint = model.slashArgumentHint, let typed = Self.textBeforeHint(draft: model.draft, caret: model.draftCaret) {
                // 點選需要參數的 slash 指令後，游標後淡淡顯示要填什麼(#45)。游標前的字透明，只為了把提示排在它後面。
                Text(Self.ghost(draft: typed, hint: hint))
                    .lineLimit(1)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .allowsHitTesting(false)
                    .accessibilityLabel(Text("Argument: \(hint)"))
                    .accessibilityIdentifier("composer.argumentHint")
            }
            if model.draft.isEmpty {
                Text(verbatim: placeholder)
                    // 群組名稱可能很長:提示只占一行,全名在朗讀標籤與說明卡。
                    .lineLimit(1)
                    .foregroundStyle(.palette(.inkSecondary))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
    }

    /// 輸入框的提示(也是朗讀標籤)。
    private var placeholder: String {
        switch model.placeholderKind {
        case .message: String(localized: "Message")
        case .tellAgent: String(localized: "Or tell the agent what to do")
        case .group(let name?): String(localized: "Message the group “\(name)”")
        case .group(nil): String(localized: "Message the group")
        }
    }

    /// 參數提示要排在後面的字(游標前);游標後同一行還有字時不顯示，避免提示疊在字上(#230)。
    static func textBeforeHint(draft: String, caret: Int?) -> String? {
        let text = draft as NSString
        guard let caret, caret <= text.length else { return nil }
        let restOfLine = text.substring(from: caret).prefix { !$0.isNewline }
        guard restOfLine.allSatisfy(\.isWhitespace) else { return nil }
        return text.substring(to: caret)
    }

    private static func ghost(draft: String, hint: String) -> AttributedString {
        var typed = AttributedString(draft)
        typed.foregroundColor = .clear
        var placeholder = AttributedString(hint)
        placeholder.foregroundColor = Color.palette(.inkSecondary)
        placeholder.font = .purrdr(.inlineCode(of: .body))
        return typed + placeholder
    }

    // MARK: - 按鈕

    private static let cardCornerRadius: CGFloat = 24

    private var cellularWarningShown: Binding<Bool> {
        Binding { model.cellularUploadWarning != nil } set: { if !$0 { model.dismissCellularWarning() } }
    }

    private func send() {
        // 送出就收起鍵盤，看得到 Agent 的回覆;被步驟擋下放回草稿時，再點輸入框繼續打(#329)。
        isFocused = false
        Task { await model.send() }
    }

    /// 接受建議(點建議列，或輸入框空白時按硬體鍵盤 Tab):填入輸入框並叫出鍵盤，游標在結尾。沒有建議回 `false`。
    @discardableResult
    private func acceptSuggestion() -> Bool {
        guard model.acceptSuggestion() else { return false }
        isFocused = true
        return true
    }
}

/// 送出鈕：唯一 tinted 主要動作(44pt),送出中顯示轉圈。輸入列與展開畫面共用。
/// 外觀一律無陰影(bordered 系列，不用玻璃)。
struct ComposerSendButton: View {
    let model: ConversationModel
    let identifier: String
    let action: () -> Void

    private var appearance: ComposerSendAppearance {
        ComposerSendAppearance(canSend: model.canSend, isSending: model.isSending)
    }

    var body: some View {
        styled(Button {
            if appearance.isTappable { action() }
        } label: {
            Group {
                if model.isSending {
                    ProgressView()
                        .tint(.palette(.onAccent))
                } else {
                    Image(systemName: "arrow.up")
                        .fontWeight(.semibold)
                }
            }
            .brandSolidLabel()
            .frame(width: 30, height: 30)
        })
        .buttonBorderShape(.circle)
        .frame(minWidth: 44, minHeight: 44)
        // 送出中不用 .disabled:系統 prominent 的停用外觀在深色模式是黑色實心圓。改以不接受點擊表示。
        .allowsHitTesting(appearance.isTappable)
        .disabled(appearance == .neutralDisabled)
        .accessibilityLabel(model.isSending ? Text("Sending") : Text("Send"))
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func styled(_ button: some View) -> some View {
        switch appearance {
        case .prominent, .sending:
            button.brandSolidButtonStyle()
        case .neutralDisabled:
            button.buttonStyle(NeutralDisabledCircleButtonStyle())
        }
    }
}

/// 輸入框內的停止鈕(取代送出鈕,`ComposerActionMode.stop`):點一下停止目前回合(主機有 `agent_stop` 就由主機停,舊主機或不支援的 Agent 改送 Esc),長按開出選單,強制結束要再確認(只有 herdr 的 Pane 有)。
/// 外觀與送出鈕同尺寸(44pt 觸控範圍)。
struct ComposerStopButton: View {
    let model: ConversationModel

    var body: some View {
        Menu {
            if model.features.forceQuit {
                Button("Force Quit…", systemImage: "xmark.octagon", role: .destructive) {
                    model.confirmsForceQuit = true
                }
                .disabled(!model.canForceQuit)
                .accessibilityIdentifier("composer.stop.forceQuit")
            }
        } label: {
            Image(systemName: "stop.fill")
                .fontWeight(.semibold)
                .brandSolidLabel()
                .frame(width: 30, height: 30)
        } primaryAction: {
            Task { await model.stop() }
        }
        .menuStyle(.button)
        .brandSolidButtonStyle()
        .buttonBorderShape(.circle)
        .frame(minWidth: 44, minHeight: 44)
        // 停某一個子 Agent 的期間停用(#1722)。
        .disabled(model.isStoppingSubagent)
        .accessibilityLabel(Text("Stop \(model.agentName)"))
        .accessibilityHint(model.isStoppingSubagent
            ? Text("Stopping one background agent…")
            : model.features.forceQuit
            ? Text("Interrupts the agent’s current turn. Touch and hold for Force Quit.")
            : Text("Interrupts the agent’s current turn."))
        .accessibilityIdentifier("composer.stop")
    }
}

/// 停用的輸入列圓鈕(加入):中性填色圓(`controlFill`)、次要字色。不用系統 `.bordered` 的停用外觀,它在深色模式幾乎看不見。
struct ComposerCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.palette(.inkSecondary))
            .padding(7)
            .disabledControl(Circle())
    }
}

/// 輸入列的圓形次要鈕:可按時是系統 `.bordered` 圓鈕(與模型膠囊同款),停用時換 `ComposerCircleButtonStyle`。
private struct ComposerCircleButton: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if isEnabled {
            content.composerSecondaryButtonStyle().buttonBorderShape(.circle)
        } else {
            content.buttonStyle(ComposerCircleButtonStyle())
        }
    }
}

extension View {
    /// 輸入列次要圓鈕(加入圖片、收起鍵盤):中性色、無陰影(紅色只給送出)。
    func composerSecondaryButtonStyle() -> some View {
        buttonStyle(.bordered).tint(.palette(.ink))
    }

    /// 輸入列的圓形次要鈕外觀(加入)。
    func composerCircleButtonStyle() -> some View {
        modifier(ComposerCircleButton())
    }
}

// MARK: - 提示

/// 輸入列上方的提示卡外觀(Shell 模式、核准理由共用):整寬、卡片底、圓角 12。
private struct ComposerHintCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .card(cornerRadius: 12)
    }
}

/// 提示卡裡的說明文字(圖示加一句話)。
private struct ComposerHintLabel: View {
    let text: LocalizedStringKey
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(.palette(.ink))
            .keepsIconColor()
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Shell 模式提示(F6.4):Claude 聊天的草稿以 `!` 開頭時，說明這會在 agent 的 shell 執行，不會送給 Claude。
struct ShellModeHint: View {
    var body: some View {
        ComposerHintLabel(text: "This runs on the host and won’t be sent to Claude.", symbol: "terminal")
            .modifier(ComposerHintCard())
            .accessibilityIdentifier("composer.shellHint")
    }
}

/// 群組聊天:送出前說明整個群組都看得到、沒有指名時由誰回答。
struct GroupPostHint: View {
    let group: GroupPost

    var body: some View {
        ComposerHintLabel(text: text, symbol: "person.3")
            .modifier(ComposerHintCard())
            .accessibilityIdentifier("composer.groupHint")
    }

    private var text: LocalizedStringKey {
        if let name = group.name {
            "Everyone in the group “\(name)” sees this. This agent answers unless you name another with @."
        } else {
            "Everyone in the group sees this. This agent answers unless you name another with @."
        }
    }
}

/// 不能從手機送訊息的對話:說明原因與去哪裡送。
struct SendLockHint: View {
    let lock: SendLock

    var body: some View {
        ComposerHintLabel(text: text, symbol: "lock")
            .modifier(ComposerHintCard())
            .accessibilityIdentifier("composer.sendLock")
    }

    private var text: LocalizedStringKey {
        switch lock {
        case .group(let name, let source): "You can’t message the group “\(name)” from this device. Open \(source) on your host to send."
        case .chat(let source): "You can’t send messages in this chat from this device. Open \(source) on your host to send. If this is a group, updating the host service may let you send here."
        }
    }
}

/// 核准等待中(#976):輸入列的文字會當拒絕理由送出;可以取消、改成一般訊息。
struct DenyReasonHint: View {
    /// 理由送出後結果不明,扣著等使用者決定。
    var isHeld = false
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ComposerHintLabel(
                text: isHeld
                    ? "Your note may not have arrived. It won’t be sent as a message unless you choose to."
                    : "Your message will deny this request and tell the agent why.",
                symbol: "hand.raised")
            // 44pt 要放在按鈕的 label 裡(frame 在按鈕外面只撐版面,觸控目標與 accessibility 節點仍是文字那 16pt)。
            Button(action: cancel) { HitTarget("Send as a Normal Message") }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.palette(.accentText))
            .accessibilityIdentifier("composer.denyReasonHint.cancel")
        }
        .modifier(ComposerHintCard())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.denyReasonHint")
    }
}

/// 送出與中斷的提示：留在畫面上直到使用者關閉、下一次送出或對話紀錄確認(不自動消失,R-P11)。
struct SendNoticeView: View {
    let notice: SendNotice
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(notice.text, systemImage: notice.symbol)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.palette(.inkSecondary))
            .accessibilityLabel(Text("Dismiss"))
            .accessibilityIdentifier("composer.notice.dismiss")
        }
        .padding(.leading, 12)
        .card(cornerRadius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.notice")
    }
}

extension SendNotice {
    var text: String {
        switch self {
        case .needsAnswer: String(localized: "The agent is waiting for an answer. Answer it first, then send.")
        case .agentGone: String(localized: "This pane no longer has an agent. Your message wasn’t sent.")
        case .superseded: String(localized: "This pane is running a different chat now. Your message wasn’t sent.")
        case .offline: String(localized: "Can’t reach the host. Your message wasn’t sent.")
        case .rejected(let message): String(localized: "Couldn’t send: \(message)")
        case .sourceUnavailable: HostErrorText.hostServiceMessage(.agentSourceUnavailable(message: ""))
        case .noResponse: String(localized: "The agent didn’t pick up the message. It may be stuck on a prompt; check the terminal, then try again.")
        case .unconfirmed(.connectionLost): String(localized: "The connection dropped while sending. The message may have arrived; check the chat before sending again.")
        case .unconfirmed(.mayBeInTerminal): String(localized: "Couldn’t confirm delivery. The message may be stuck in the terminal.")
        case .unconfirmed(.codexNoReceipt): String(localized: "Sent to Codex, but Codex hasn’t confirmed it yet. Check the host before trying again.")
        case .groupRefused: String(localized: "The group didn’t accept the message, so nothing was sent. The group may have changed, or one of its members may be waiting for an answer.")
        case .actionRefused: String(localized: "The app for this chat didn’t accept the message, so nothing was sent.")
        case .unconfirmed(.unproven): String(localized: "Couldn’t confirm delivery. Check the chat before sending again.")
        case .unconfirmed(.hostRestarted): String(localized: "The host restarted before this message finished. Check the chat before sending again.")
        case .modelSwitchFailed: String(localized: "Couldn’t switch the model. This chat keeps using its current model.")
        case .readOnlyDevice: String(localized: "This device is paired read-only, so it can’t send anything to this host.")
        case .denyReasonHasSecret: String(localized: "This note looks like it has a password or key. Remove it, then send again.")
        case .denyReasonNotSent: String(localized: "Couldn’t send your note. Check your connection, then try again.")
        case .denyReasonUnconfirmedAtSource(let name): String(localized: "Couldn’t confirm the answer. Check it in \(name).")
        case .denyReasonUnconfirmed: String(localized: "Couldn’t confirm the answer. Check the terminal.")
        case .denyReasonEnded: String(localized: "The agent isn’t waiting for this approval anymore. Your note is still here; send it as a normal message if you like.")
        case .denyReasonTerminalOnly: String(localized: "Answer this in the terminal.")
        case .denyReasonScreenChanged: String(localized: "The screen changed. Look at the latest options.")
        case .denyReasonRequestChanged: String(localized: "This request has changed. Look at the latest one.")
        case .denyReasonRejected(let message): message
        case .resending: String(localized: "The connection dropped. Sending again…")
        case .denyReasonNotDelivered: String(localized: "Denied, but your note didn’t reach the agent. It’s back in the box; send it as a normal message if you like.")
        case .denyReasonTooLong: String(localized: "Your note is too long. Keep it under 2,000 characters, then send again.")
        case .attachmentLimit: String(localized: "You can attach up to 10 items to a message.")
        case .attachOffline: String(localized: "Attachments can be added once you’re connected.")
        case .imageUnreadable: String(localized: "Couldn’t read that image.")
        case .imageTooLarge: String(localized: "This image is over 20 MB.")
        case .uploadFailed: String(localized: "Couldn’t upload the image to the host. Your message wasn’t sent; try again.")
        case .fileTooLarge(let size, let limit):
            String(localized: "This file is \(Self.byteCount(size)). Files sent to the host can be up to \(Self.byteCount(limit)).")
        case .fileUnreadable: String(localized: "Couldn’t read that file.")
        case .fileUploadFailed: String(localized: "Couldn’t upload the file to the host. Try again.")
        case .videoTooLong: String(localized: "This video is too long to send, even after shrinking it. Trim it shorter, then add it again.")
        case .videoUnreadable: String(localized: "Couldn’t read that video.")
        case .hostServiceUpdateRequired(let installedVersion):
            HostErrorText.message(for: HostServiceError.hostServiceUpdateRequired(.fileUpload, installedVersion: installedVersion))
        }
    }

    private static func byteCount(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    var symbol: String {
        switch self {
        case .needsAnswer: "exclamationmark.circle"
        case .agentGone, .superseded: "xmark.bubble"
        case .readOnlyDevice: "lock"
        case .denyReasonHasSecret, .denyReasonNotSent, .denyReasonUnconfirmed, .denyReasonUnconfirmedAtSource, .denyReasonTerminalOnly, .denyReasonScreenChanged, .denyReasonRequestChanged, .denyReasonRejected, .denyReasonEnded, .denyReasonTooLong, .denyReasonNotDelivered: "exclamationmark.triangle"
        case .offline, .resending: "wifi.slash"
        case .rejected, .sourceUnavailable, .actionRefused, .groupRefused, .noResponse, .uploadFailed, .modelSwitchFailed: "exclamationmark.triangle"
        case .attachmentLimit, .imageUnreadable, .imageTooLarge: "photo"
        case .attachOffline: "wifi.slash"
        case .fileTooLarge, .fileUnreadable: "doc"
        case .videoTooLong, .videoUnreadable: "video"
        case .fileUploadFailed: "exclamationmark.triangle"
        case .hostServiceUpdateRequired: "arrow.down.circle"
        case .unconfirmed: "questionmark.circle"
        }
    }
}

// MARK: - 回音

/// 還沒被對話紀錄確認的使用者訊息。外觀同使用者泡泡;失敗時下方有說明與「重試」(44pt,F6.5)。
struct EchoBubbleView: View {
    let echo: PromptEcho
    let retry: () -> Void
    /// 對話已變更時的「改送到目前的對話」(使用者點選才送)。
    var redirect: (() -> Void)?
    @Environment(\.bubbleImages) private var context

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if !echo.imageFiles.isEmpty {
                BubbleImagesView(images: echo.imageFiles.map { context.localImage($0) })
            }
            if !echo.text.isEmpty {
                Text(echo.text)
                    .textSelection(.enabled)
                    .chatBubble(.user)
                    .accessibilityLabel(Text("Your message. \(echo.text)"))
                    .bubbleWidthLimit(.user)
            }
            status
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.echo")
    }

    @ViewBuilder
    private var status: some View {
        switch echo.state {
        case .sending:
            Text("Sending…")
                .font(.caption)
                .foregroundStyle(.palette(.inkSecondary))
        case .sent:
            Text("Delivered")
                .font(.caption)
                .foregroundStyle(.palette(.inkSecondary))
        case .failed(let failure):
            HStack(spacing: 4) {
                ErrorLabel(failure.text, area: "ComposerView", error: failure)
                    .font(.caption)
                Button(action: retry) { HitTarget("Retry") }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.palette(.accentText))
                    .accessibilityIdentifier("conversation.echo.retry")
            }
            if echo.offersRedirect, let redirect {
                Button(action: redirect) { HitTarget("Send to Current Chat") }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.palette(.accentText))
                    .accessibilityIdentifier("conversation.echo.redirect")
            }
        }
    }
}

/// 離線佇列裡的訊息(#301,原型 #t301-b 泡泡上標「排隊中」):半透明的使用者泡泡，下方「排隊中 · 連上後送出」;
/// 長按取消。沒送出的泡泡紅框，下方寫原因與「放回輸入框」「刪除」。
struct QueuedPromptBubbleView: View {
    let prompt: QueuedPrompt
    let putBack: () -> Void
    let delete: () -> Void

    var body: some View {
        PendingBubbleRow(text: prompt.text, bubbleLabel: accessibilityLabel) {
            status
        }
        .listContextMenu {
            if prompt.problem == nil {
                Button("Cancel Sending", systemImage: "xmark", role: .destructive, action: delete)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.queued")
    }

    private var accessibilityLabel: Text {
        if let problem = prompt.problem {
            Text(verbatim: "\(problem.text) \(prompt.text)")
        } else {
            Text("Your message, queued until reconnected. \(prompt.text)")
        }
    }

    @ViewBuilder
    private var status: some View {
        if let problem = prompt.problem {
            HStack(spacing: 4) {
                ErrorLabel(problem.text, area: "ComposerView", error: problem)
                    .foregroundStyle(.palette(.destructive))
                    .accessibilityIdentifier("conversation.queued.problem")
                Button(action: putBack) { HitTarget("Put Back") }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("conversation.queued.putBack")
                Button(role: .destructive, action: delete) { HitTarget("Delete") }
                    .foregroundStyle(.palette(.destructive))
                    .accessibilityIdentifier("conversation.queued.delete")
            }
            .tint(.palette(.accentText))
        } else {
            HStack(spacing: 4) {
                Label("Queued · Sends when reconnected", systemImage: "clock")
                    .foregroundStyle(.palette(.inkSecondary))
                    .keepsIconColor()
                    .accessibilityIdentifier("conversation.queued.status")
                Button(action: delete) { HitTarget("Cancel") }
                    .accessibilityIdentifier("conversation.queued.cancel")
            }
        }
    }
}

extension QueuedPrompt.Problem {
    var text: String {
        switch self {
        case .expired: String(localized: "This message waited more than 10 minutes, so it wasn’t sent.")
        case .conversationChanged: String(localized: "The conversation changed, so this message wasn’t sent.")
        case .needsAnswer: String(localized: "The agent is waiting for your answer, so this message wasn’t sent.")
        case .notDelivered: String(localized: "The host didn’t accept this message.")
        case .mayHaveBeenSent: String(localized: "This message may have arrived. Check the chat before sending it again.")
        }
    }
}

extension EchoFailure {
    var text: String {
        switch self {
        case .noResponse: String(localized: "Not Delivered")
        case .unconfirmed: String(localized: "Not Confirmed")
        }
    }
}

// MARK: - 文字輸入

/// 輸入框的設定與回呼(`ComposerTextEditor` 的 UIKit 版與 macOS 替代版共用)。
struct ComposerEditorOptions {
    var identifier = "composer.text"
    /// 輸入框的提示，也當朗讀標籤。
    var placeholder: String
    var canSend: Bool
    /// slash 選單顯示時攔截硬體鍵盤的上下、Return、Tab、Esc(回傳 true 表示已處理)。
    var slashKey: (SlashMenuModel.Key) -> Bool
    /// slash 選單沒處理的硬體鍵盤 Tab(接受建議提示詞，#123;回傳 true 表示已處理，否則交給系統)。
    var tabKey: () -> Bool = { false }
    /// 訊息中間要上色的 slash 指令名稱(#469);開頭的指令不論有沒有在裡面都上色。
    var inlineSlashNames: Set<String> = []
    /// 組字狀態(有 marked text)改變時呼叫(#138)。
    var onComposingChange: (Bool) -> Void = { _ in }
    /// 程式改寫草稿時要放的游標(UTF-16 位置);`nil` 時保持與結尾的距離。
    var caret: Int?
    /// 游標或選取範圍改變時回報(文字、游標;有選取範圍時游標為 `nil`),在寫回草稿之前呼叫(#230)。
    var onCaretChange: (String, Int?) -> Void = { _, _ in }
    /// 貼上(Command-V 或編輯選單)時要當圖片附件還是交給系統。
    var pasteAction: () -> ComposerPaste.Action
    var onPasteImages: () -> Void
    var onSend: () -> Void
    /// 輸入列目前是收合的一列：沒內容時與有一行內容時都只佔一行高(#512)。
    var isCollapsedLayout = false
    /// 目前輸入框比「收合時的寬度」多出的寬度:量行數一律以收合時的寬度為準，形態切換不會讓量測結果跟著變(#512)。
    var measureWidthReduction: CGFloat = 0
    /// 內容需要的行數變了(含組字中的字);在排版之後回報。
    var onLineMeasure: (ComposerLineMeasure) -> Void = { _ in }
}

#if canImport(UIKit)
import UIKit

/// 多行輸入框(UITextView):需要看到輸入法組字狀態(`markedTextRange`)與硬體鍵盤的 Return,SwiftUI 的 TextField 拿不到。
struct ComposerTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    /// 鍵盤上方可用高度，由輸入框回報;只用來讓 SwiftUI 在它變了時重新量高度。
    var availableHeight: Binding<CGFloat?> = .constant(nil)
    var options: ComposerEditorOptions

    static let insets = UIEdgeInsets(top: 11, left: 8, bottom: 11, right: 8)

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> KeyHandlingTextView {
        let view = KeyHandlingTextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = Self.insets
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityIdentifier = options.identifier
        view.accessibilityLabel = options.placeholder
        view.text = text
        view.highlightSlashToken()
        // 可能在排版中回報：等這次更新結束再寫狀態。
        let availableHeight = availableHeight
        view.onAvailableHeightChange = { height in
            DispatchQueue.main.async { availableHeight.wrappedValue = height }
        }
        return view
    }

    func updateUIView(_ view: KeyHandlingTextView, context: Context) {
        context.coordinator.parent = self
        view.accessibilityLabel = options.placeholder
        view.returnAction = { modifiers, isComposing in
            ComposerKeys.actionForReturn(modifiers: modifiers, canSend: options.canSend, isComposing: isComposing)
        }
        view.onSend = options.onSend
        view.slashKey = options.slashKey
        view.tabKey = options.tabKey
        view.inlineSlashNames = options.inlineSlashNames
        view.pasteAction = options.pasteAction
        view.onPasteImages = options.onPasteImages
        view.onLineMeasure = options.onLineMeasure
        view.isCollapsedLayout = options.isCollapsedLayout
        view.measureWidthReduction = options.measureWidthReduction
        // 程式改寫草稿：組字中延後到組字結束，不打斷正在組的字(#138)。
        if view.text != text,
           let applied = context.coordinator.overwrite.request(text, current: view.text, isComposing: view.markedTextRange != nil) {
            view.replaceText(with: applied, caret: applied == text ? options.caret : nil)
        }
        if isFocused, !view.isFirstResponder, view.window != nil {
            // 程式要求聚焦(點「Type something.」#120、接受建議後叫出鍵盤 #123):等這次畫面更新結束再取得焦點。
            let coordinator = context.coordinator
            DispatchQueue.main.async {
                if coordinator.parent.isFocused, !view.isFirstResponder { view.becomeFirstResponder() }
            }
        }
        if !isFocused, view.isFirstResponder {
            // 不在畫面更新中 resign:resign 時 UIKit 會問 hosting view 的 responder,又觸發同一張 AttributeGraph 的更新，
            // 形成循環，主執行緒卡上數分鐘(#34 的 UI 測試抓到)。等這次更新結束再收起，那時焦點仍是 false 才收。
            let coordinator = context.coordinator
            DispatchQueue.main.async {
                if !coordinator.parent.isFocused, view.isFirstResponder { view.resignFirstResponder() }
            }
        }
    }

    /// 只回答高度。要不要內捲由視圖依實際寬度決定(`KeyHandlingTextView.layoutSubviews`):
    /// SwiftUI 也會以 0 與無限寬度探問理想大小，拿探問的結果切換內捲會把捲動位置歸零(#94)。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KeyHandlingTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        var height = uiView.sizing(contentHeight: fitting).height
        // 卡片上方的元素與鍵盤擠掉空間時讓出高度(不壓到按鈕列，#187);框內捲動由 layoutSubviews 依實際高度決定。
        if let proposed = proposal.height, proposed < height {
            height = max(proposed, ComposerSizing.minHeight)
        }
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextEditor
        /// 組字中延後的程式覆寫。
        var overwrite = ComposerOverwrite()
        private var reportedComposing = false

        init(parent: ComposerTextEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            syncDraft(from: textView)
            (textView as? KeyHandlingTextView)?.contentDidChange()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            // 取消組字時文字可能沒變，只有選取範圍變。
            if textView.markedTextRange == nil, overwrite.isPending || reportedComposing { syncDraft(from: textView) }
            // 只移動游標(文字已同步):打字時文字還沒寫回，由 syncDraft 一起回報。
            if textView.markedTextRange == nil, textView.text == parent.text { reportCaret(of: textView) }
            (textView as? KeyHandlingTextView)?.contentDidChange()
        }

        /// 把輸入框文字寫回草稿。組字開始先標記再寫、結束先寫再取消標記，slash 選單只看到確認的文字。
        private func syncDraft(from textView: UITextView) {
            let isComposing = textView.markedTextRange != nil
            if let resolved = overwrite.inputChanged(textView.text, isComposing: isComposing) {
                (textView as? KeyHandlingTextView)?.replaceText(with: resolved)
                reportCaret(of: textView)
                parent.text = resolved
                reportComposing(false)
                return
            }
            // 有延後的覆寫時草稿維持程式要的內容，組字結束再合併。
            guard !overwrite.isPending else { return }
            if isComposing { reportComposing(true) }
            reportCaret(of: textView)
            parent.text = textView.text
            if !isComposing { reportComposing(false) }
        }

        private func reportCaret(of textView: UITextView) {
            let selection = textView.selectedRange
            parent.options.onCaretChange(textView.text, selection.length == 0 ? selection.location : nil)
        }

        private func reportComposing(_ isComposing: Bool) {
            guard reportedComposing != isComposing else { return }
            reportedComposing = isComposing
            parent.options.onComposingChange(isComposing)
        }

        // 收起鍵盤是在 updateUIView 裡 resign,這時 binding 已經是 false:只在值不同時才寫，避免在畫面更新中改狀態。
        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
            (textView as? KeyHandlingTextView)?.contentDidChange()
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused { parent.isFocused = false }
            (textView as? KeyHandlingTextView)?.contentDidChange()
        }
    }
}

/// 攔截硬體鍵盤 Return 的 UITextView。軟體鍵盤不經過 `pressesBegan`,所以 Return 永遠換行。
final class KeyHandlingTextView: UITextView {
    var returnAction: ((ReturnModifiers, Bool) -> ComposerKeyAction)?
    var onSend: (() -> Void)?
    var slashKey: ((SlashMenuModel.Key) -> Bool)?
    var tabKey: (() -> Bool)?
    private var handled = Set<UIPress>()
    var pasteAction: (() -> ComposerPaste.Action)?
    var onPasteImages: (() -> Void)?
    /// 草稿或游標變了，下次排版要重新判斷內捲並跟上游標。
    private var needsCaretFollow = false
    private var measuredSize = CGSize.zero
    /// 鍵盤的最後位置(螢幕座標);收起時在螢幕外。
    private var keyboardFrameInScreen: CGRect?
    private var observesKeyboard = false
    /// 鍵盤上方可用高度：視窗安全區域內、鍵盤以上;iPad 分割畫面依當下視窗。
    private(set) var availableHeight: CGFloat?
    var onAvailableHeightChange: ((CGFloat?) -> Void)?
    var onLineMeasure: ((ComposerLineMeasure) -> Void)?
    private var reportedMeasure: ComposerLineMeasure?

    /// 輸入列收合時沒有內容與一行內容都只佔一行高;展開才有兩行的底(#187、#512)。
    var isCollapsedLayout = false {
        didSet { if oldValue != isCollapsedLayout { invalidateIntrinsicContentSize(); setNeedsLayout() } }
    }

    /// 量行數時要從寬度扣掉的值(展開時比收合時寬出的部分)。
    var measureWidthReduction: CGFloat = 0 {
        didSet { if oldValue != measureWidthReduction { contentDidChange() } }
    }

    /// 內容以「收合時的寬度」排版需要幾行(組字中的字也算);單行時一併回報填滿的比例(遲滯用)。
    func lineMeasure() -> ComposerLineMeasure {
        let width = bounds.width - measureWidthReduction - textContainerInset.left - textContainerInset.right
            - 2 * textContainer.lineFragmentPadding
        guard !text.isEmpty, width > 1 else { return .empty }
        let font = font ?? .preferredFont(forTextStyle: .body)
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        let lines = max(1, Int(((rect.height - font.firstLineExtra) / font.lineAdvance).rounded()))
        return ComposerLineMeasure(lines: lines, fill: lines == 1 ? min(1, Double(rect.width / width)) : 1)
    }

    private func reportLineMeasure() {
        let measure = lineMeasure()
        guard measure != reportedMeasure else { return }
        reportedMeasure = measure
        // 在排版中:等這次更新結束再寫 SwiftUI 狀態。
        let report = onLineMeasure
        DispatchQueue.main.async { report?(measure) }
    }

    /// 依目前字級與可用高度，內容高 `contentHeight` 時輸入框的高度與是否內捲(#137)。
    func sizing(contentHeight: CGFloat) -> ComposerHeight {
        ComposerSizing.height(metrics(contentHeight: contentHeight), isEmpty: text.isEmpty || isCollapsedLayout, availableHeight: availableHeight.map(Double.init))
    }

    /// 目前字級與內距下，內容高 `contentHeight` 的量測。
    private func metrics(contentHeight: CGFloat) -> ComposerTextMetrics {
        let font = font ?? .preferredFont(forTextStyle: .body)
        return ComposerTextMetrics(
            contentHeight: contentHeight, lineHeight: font.lineAdvance,
            verticalInsets: textContainerInset.top + textContainerInset.bottom, firstLineExtra: font.firstLineExtra)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, !observesKeyboard {
            observesKeyboard = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardWillChangeFrame(_:)),
                name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        }
        updateAvailableHeight()
    }

    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        keyboardFrameInScreen = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        updateAvailableHeight()
    }

    private func updateAvailableHeight() {
        let measured = measureAvailableHeight()
        guard measured != availableHeight else { return }
        availableHeight = measured
        contentDidChange()
        onAvailableHeightChange?(measured)
    }

    private func measureAvailableHeight() -> CGFloat? {
        guard let window, let screen = window.windowScene?.screen else { return nil }
        var bottom = window.bounds.maxY - window.safeAreaInsets.bottom
        if let keyboardFrameInScreen {
            let overlap = window.convert(keyboardFrameInScreen, from: screen.coordinateSpace).intersection(window.bounds)
            if !overlap.isNull, overlap.height > 0 { bottom = min(bottom, overlap.minY) }
        }
        return max(0, bottom - window.safeAreaInsets.top)
    }

    /// 程式改寫草稿(送出、被拒恢復)時，游標保持與結尾的距離(F6.3);有指定游標(選定 slash 指令，#230)時放在那裡。
    func replaceText(with newText: String, caret: Int? = nil) {
        let fromEnd = (text as NSString).length - selectedRange.location - selectedRange.length
        text = newText
        let length = (newText as NSString).length
        let location = caret.map { min(max(0, $0), length) } ?? max(0, length - max(0, fromEnd))
        selectedRange = NSRange(location: location, length: 0)
        contentDidChange()
    }

    /// 打字、組字、程式改寫草稿或移動游標後呼叫。
    func contentDidChange() {
        needsCaretFollow = true
        highlightSlashToken()
        setNeedsLayout()
    }

    /// 訊息中間要上色的 slash 指令名稱(#469);變了就重畫著色。
    var inlineSlashNames: Set<String> = [] {
        didSet { if oldValue != inlineSlashNames { highlightSlashToken() } }
    }

    /// 開頭的 skill／slash 指令與訊息中間在清單裡的指令用主色(`tintColor`,跟著 SwiftUI 的 tint;#329、#469),其餘是主要文字色。組字中不動(改屬性會打斷組字)。
    func highlightSlashToken(force: Bool = false) {
        guard markedTextRange == nil else { return }
        let storage = textStorage
        let whole = NSRange(location: 0, length: storage.length)
        let ink = PaletteColor.ink.uiColor
        // 接著打的字照一般顏色:指令送出或刪光後,UIKit 會把它的綠色留給下一個字,所以每次都設,不只在重畫時。
        defer { typingAttributes[.foregroundColor] = ink }
        let tokens = SlashToken.ranges(in: text, known: inlineSlashNames).map { NSRange($0, in: text) }
        guard force || !isPainted(tokens: tokens, ink: ink) else { return }
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: ink, range: whole)
        for token in tokens { storage.addAttribute(.foregroundColor, value: Self.commandTint, range: token) }
        storage.endEditing()
    }

    /// 每個字的顏色都已經對了:指令是 `commandTint`,其餘是一般色(任何別的顏色都不算)。
    private func isPainted(tokens: [NSRange], ink: UIColor) -> Bool {
        var isRight = true
        textStorage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: textStorage.length)) { value, range, stop in
            let color = value as? UIColor
            let inTokens = tokens.reduce(0) { $0 + NSIntersectionRange($1, range).length }
            // 整段都是一般字,或整段都在指令裡;跨兩邊的同色區段一定有一邊不對。
            isRight = (inTokens == 0 && color == ink) || (inTokens == range.length && color == Self.commandTint)
            if !isRight { stop.pointee = true }
        }
        return isRight
    }

    /// 指令著色:綠色文字 `accent-text`。
    /// 只建一份:動態色每次建立都是不同物件、彼此不相等,`isPainted` 要拿同一份比。
    private static let commandTint = PaletteColor.accentText.uiColor

    /// 輸入元件的 tint 是選取色(App 主色綠,#1366):輸入法指示膠囊(聽寫、「國」)、游標與選取反白都跟著,深色白底深字、淺色黑底淺字。
    /// 指令著色仍用繼承來的主色(`commandTint`)。
    /// getter 固定回傳 selectionTint:setter 照存給 super,但外部設定 tint 不會讓這個元件變色(刻意,#1366)。
    override var tintColor: UIColor! {
        get { UIColor.selectionTint }
        set { super.tintColor = newValue }
    }

    /// 主題、深淺色或高對比改變時 tint 跟著變:重畫指令著色。
    override func tintColorDidChange() {
        super.tintColorDidChange()
        highlightSlashToken(force: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateAvailableHeight()
        // 使用者自己捲動時也會排版：只在內容、游標或大小變了才動捲動位置，不把人拉回游標。
        guard needsCaretFollow || bounds.size != measuredSize, bounds.width > 0 else { return }
        needsCaretFollow = false
        measuredSize = bounds.size
        let contentHeight = sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height
        reportLineMeasure()
        let scrolls = sizing(contentHeight: contentHeight).scrolls || contentHeight > bounds.height + 0.5
        if isScrollEnabled != scrolls { isScrollEnabled = scrolls }
        if scrolls { scrollCaretIntoView(contentHeight: contentHeight) }
    }

    /// 讓捲動位置包含游標(組字中是組字尾端)。直接設 `contentOffset`:`scrollRangeToVisible` 在剛開啟內捲時不會動，
    /// `contentSize` 也可能還沒更新，所以用量好的內容高度。
    private func scrollCaretIntoView(contentHeight: CGFloat) {
        guard let caretPosition = selectedTextRange?.end else { return }
        let caret = caretRect(for: caretPosition)
        guard !caret.isNull, !caret.isInfinite, caret.height > 1 else { return }
        let maxOffset = max(0, contentHeight - bounds.height)
        var offset = contentOffset.y
        if caret.maxY + textContainerInset.bottom > offset + bounds.height {
            offset = caret.maxY + textContainerInset.bottom - bounds.height
        } else if caret.minY - textContainerInset.top < offset {
            offset = caret.minY - textContainerInset.top
        }
        offset = min(max(0, offset), maxOffset)
        if offset != contentOffset.y { setContentOffset(CGPoint(x: contentOffset.x, y: offset), animated: false) }
    }

    /// 剪貼簿只有圖片時，貼上是加成附件(#37 故事 33);其他照系統貼上文字。
    override func paste(_ sender: Any?) {
        if pasteAction?() == .attachImages {
            onPasteImages?()
            return
        }
        super.paste(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), pasteAction?() == .attachImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// 硬體鍵盤的按鍵 → slash 選單操作(沒有修飾鍵、不在組字中)。
    private func slashMenuKey(for key: UIKey) -> SlashMenuModel.Key? {
        guard markedTextRange == nil, key.modifierFlags.intersection([.command, .shift, .alternate, .control]).isEmpty else { return nil }
        switch key.keyCode {
        case .keyboardUpArrow: return .up
        case .keyboardDownArrow: return .down
        case .keyboardReturnOrEnter, .keyboardTab: return .select
        case .keyboardEscape: return .dismiss
        default: return nil
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var passThrough = Set<UIPress>()
        for press in presses {
            if let key = press.key, let menuKey = slashMenuKey(for: key), slashKey?(menuKey) == true {
                handled.insert(press)
                continue
            }
            if let key = press.key, key.keyCode == .keyboardTab, markedTextRange == nil,
               key.modifierFlags.intersection([.command, .shift, .alternate, .control]).isEmpty, tabKey?() == true {
                handled.insert(press)
                continue
            }
            guard let key = press.key, key.keyCode == .keyboardReturnOrEnter, let returnAction else {
                passThrough.insert(press)
                continue
            }
            var modifiers = ReturnModifiers()
            if key.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if key.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if key.modifierFlags.contains(.alternate) { modifiers.insert(.option) }
            switch returnAction(modifiers, markedTextRange != nil) {
            case .system:
                passThrough.insert(press)
            case .send:
                handled.insert(press)
                onSend?()
            case .insertNewline:
                handled.insert(press)
                insertText("\n")
            case .ignore:
                handled.insert(press)
            }
        }
        if !passThrough.isEmpty { super.pressesBegan(passThrough, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.subtracting(handled)
        handled.subtract(presses)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.subtracting(handled)
        handled.subtract(presses)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }
}
#else
/// macOS(`swift test` 編譯用)的替代：多行 TextField。
struct ComposerTextEditor: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    var availableHeight: Binding<CGFloat?> = .constant(nil)
    var options: ComposerEditorOptions
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, axis: .vertical)
            .lineLimit(Int(ComposerSizing.emptyLines)...Int(ComposerSizing.maxLines))
            .inputFieldTint()
            .textFieldStyle(.plain)
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .focused($focused)
            .onChange(of: focused) { isFocused = focused }
            .onChange(of: isFocused) { focused = isFocused }
            .accessibilityIdentifier(options.identifier)
    }
}
#endif
