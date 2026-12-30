import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 變更頁(#310,原型 `#t310-a`「清單 → 單檔 diff」):分支與檔案數、變更清單(種類、+/−),點檔案推入單檔 diff。
/// 有評論時底部固定「N 則評論，共 M 個檔案 · 送出評論」。
struct ChangesView: View {
    let model: ChangesModel
    /// 送出評論:確認過的內容交給聊天(收下了才清評論、回到聊天)。
    let submit: (ChangesModel.PreparedReview) -> Void

    var body: some View {
        content
            .navigationTitle("Changes")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .modifier(ChangesReviewSending(model: model, submit: submit))
            .task { if model.phase == .loading { await model.load() } }
            .pullToReload { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            // 整頁第一次載入:骨架(#626)。
            List { Section { RowsSkeleton(count: 5, identifier: "changes.loading") }.listRow() }
                .appGroupedList()
        case .failed(let problem):
            ChangesProblemView(problem: problem) { Task { await model.load() } }
        case .loaded:
            if model.files.isEmpty {
                ContentUnavailableView("No Changes", systemImage: "checkmark.circle", description: Text("The working directory matches the last commit."))
                    .emptyStateLabels()
                    .accessibilityIdentifier("changes.empty")
                    .scrollableEmptyState()
            } else {
                list
            }
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(model.files) { file in
                    // 目的地直接寫在連結上：變更頁本身是以 `navigationDestination(isPresented:)` 推入的，
                    // 再登記 value 型的目的地會讓堆疊多推一層。
                    NavigationLink {
                        ChangesFileView(model: model, path: file.path, submit: submit)
                    } label: {
                        ChangedFileRow(file: file, commentCount: model.comments.count { $0.path == file.path })
                    }
                    .accessibilityIdentifier("changes.file.\(file.path)")
                }
            } header: {
                Text(verbatim: summary)
                    .textCase(nil)
                    .accessibilityIdentifier("changes.summary")
            }
            .listRow()
        }
        .appGroupedList()
        .accessibilityIdentifier("changes.list")
    }

    /// 「master · 3 個檔案」;detached HEAD 時只有檔案數。
    private var summary: String {
        let count = String(localized: "\(model.files.count) files")
        guard let branch = model.branch else { return count }
        return "\(branch) · \(count)"
    }
}

/// 變更清單的一列：種類標記(字母，不只靠顏色)、檔名與資料夾、+/−。
private struct ChangedFileRow: View {
    let file: ChangesModel.ChangedFile
    let commentCount: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ChangeKindBadge(kind: file.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                if let folder {
                    Text(verbatim: folder)
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            Spacer(minLength: 8)
            if commentCount > 0 {
                Label { Text(verbatim: "\(commentCount)") } icon: { Image(systemName: "text.bubble") }
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
            }
            if let stats = file.stats {
                ChangeStatsText(stats: stats)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
    }

    private var name: String { file.path.split(separator: "/").last.map(String.init) ?? file.path }

    private var folder: String? {
        let parts = file.path.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : nil
    }

    private var accessibilityText: String {
        var parts = [file.path, ChangeKindBadge.title(file.kind)]
        if let stats = file.stats {
            parts.append(String(localized: "\(stats.added) added, \(stats.removed) removed"))
        }
        if commentCount > 0 { parts.append(String(localized: "\(commentCount) comments")) }
        return parts.joined(separator: ", ")
    }
}

/// 種類標記:M／A／D／U 字母加底色(色盲也看得出)。
struct ChangeKindBadge: View {
    let kind: GitChangeKind

    var body: some View {
        Text(verbatim: letter)
            .font(.purrdr(.identifier).weight(.bold))
            .foregroundStyle(.palette(.ink))
            .frame(minWidth: 22, minHeight: 22)
            .surfaceMark(.chip, in: RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel(Text(verbatim: Self.title(kind)))
    }

    private var letter: String {
        switch kind {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .untracked: "U"
        // 未知的種類:仍列出檔案，標成已修改。
        case .unrecognized: "M"
        }
    }

    static func title(_ kind: GitChangeKind) -> String {
        switch kind {
        case .modified: String(localized: "Modified")
        case .added: String(localized: "Added")
        case .deleted: String(localized: "Deleted")
        case .untracked: String(localized: "Untracked")
        case .unrecognized: String(localized: "Modified")
        }
    }
}

private struct ChangeStatsText: View {
    let stats: GitDiffStats

    var body: some View {
        HStack(spacing: 4) {
            if stats.added > 0 { Text(verbatim: "+\(stats.added)").fontWeight(.semibold) }
            if stats.removed > 0 { Text(verbatim: "−\(stats.removed)").foregroundStyle(.palette(.inkSecondary)) }
        }
        .font(.purrdr(.command))
    }
}

/// 讀不到變更的說明(不是 git repo、Agent 換了資料夾、要更新主機服務…)。
private struct ChangesProblemView: View {
    let problem: ChangesProblem
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            if case .hostServiceUpdateRequired(let installed) = problem {
                HostServiceCommandRows(
                    message: HostServiceUpdateHint.seeChangesCommand,
                    commands: HostServiceUpdates.commands(installed: installed ?? "0.0.0"), identifier: "changes.update")
            } else {
                Text(verbatim: problem.message)
            }
        } actions: {
            if problem == .failed || problem == .agentMoved || problem == .gitNotInstalled {
                Button("Try Again", action: retry)
                    .primaryInlineButton()
            }
        }
        .emptyStateLabels()
        .accessibilityIdentifier("changes.problem")
        .scrollableEmptyState()
    }

    private var symbol: String {
        if case .failed = problem { return ErrorLabel.symbolName }
        if case .hostServiceUpdateRequired = problem { return "arrow.down.circle" }
        return "plus.forwardslash.minus"
    }

    private var title: LocalizedStringKey {
        switch problem {
        case .unsupported: "Not Available on This Host"
        case .notGitRepository: "Not a Git Repository"
        case .agentMoved: "The Agent Moved"
        case .gitNotInstalled: "Git Isn’t Installed"
        case .hostServiceUpdateRequired: "Update the Host Service"
        case .failed: "Couldn’t Load Changes"
        }
    }
}

/// 單檔 diff:點行選取並寫評論，評論卡片插在那一行下面。
struct ChangesFileView: View {
    let model: ChangesModel
    let path: String
    let submit: (ChangesModel.PreparedReview) -> Void
    @State private var editing: EditingComment?

    var body: some View {
        content
            .navigationTitle(Text(verbatim: path.split(separator: "/").last.map(String.init) ?? path))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .modifier(ChangesReviewSending(model: model, submit: submit))
            .task(id: path) { await model.loadDiff(of: path) }
            .sheet(item: $editing) { target in
                ChangesCommentEditor(model: model, target: target)
                    .interruptionTask()
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.diff(of: path) {
        case .loading:
            List { Section { RowsSkeleton(count: 6, identifier: "changes.diff.loading") }.listRow() }
                .appGroupedList()
        case .failed(let problem):
            ChangesProblemView(problem: problem) { Task { await model.loadDiff(of: path) } }
        case .omitted(let reason):
            ContentUnavailableView(omissionTitle(reason), systemImage: "doc", description: Text(verbatim: reason.message))
                .emptyStateLabels()
                .accessibilityIdentifier("changes.omitted")
                .scrollableEmptyState()
        case .lines(let lines):
            if lines.isEmpty && model.outdatedComments(in: path).isEmpty {
                ContentUnavailableView("No Text Changes", systemImage: "doc", description: Text("Only the file mode or an empty file changed."))
                .emptyStateLabels()
                .scrollableEmptyState()
            } else {
                diff(lines)
            }
        }
    }

    private func diff(_ lines: [GitDiffLine]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // 那一行已經變了的評論沒有行可以插,放在最上面(#1723)。
                ForEach(model.outdatedComments(in: path)) { comment in
                    ReviewCommentCard(comment: comment) { editing = EditingComment(comment) }
                }
                ForEach(lines) { line in
                    DiffLineRow(line: line, isSelected: editing?.line.id == line.id || model.comment(on: line, in: path) != nil) {
                        editing = EditingComment(path: path, line: line)
                    }
                    .disabled(model.isConversationChanged)
                    if let comment = model.comment(on: line, in: path) {
                        ReviewCommentCard(comment: comment) { editing = EditingComment(comment) }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("changes.diff")
    }

    private func omissionTitle(_ reason: GitDiffOmission) -> LocalizedStringKey {
        switch reason {
        case .binary: "Binary File"
        case .tooLarge: "Diff Too Large"
        case .excluded, .unrecognized: "Not Shown"
        }
    }
}

/// 正在寫的評論:在某一行上,或改寫已有的一則(`commentID`)。
private struct EditingComment: Identifiable {
    let path: String
    let line: GitDiffLine
    var commentID: GitReviewComment.ID?
    var id: String { commentID?.uuidString ?? "\(path)#\(line.id)" }

    init(path: String, line: GitDiffLine) {
        self.path = path
        self.line = line
    }

    init(_ comment: GitReviewComment) {
        self.init(path: comment.path, line: comment.line)
        commentID = comment.id
    }
}

/// diff 的一行：行號、+/− 與內容(換行顯示，不橫捲)。可評論的行整列可點(點行號選行)。
private struct DiffLineRow: View {
    let line: GitDiffLine
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        if line.isCommentable {
            Button(action: select) { row }
                .buttonStyle(.plain)
                .accessibilityIdentifier("changes.line.\(line.id)")
                .accessibilityLabel(Text(verbatim: accessibilityText))
                .accessibilityHint(Text("Adds a comment on this line."))
        } else {
            row
                .accessibilityLabel(Text(verbatim: line.text))
        }
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: line.number.map(String.init) ?? "")
                .foregroundStyle(.palette(.inkSecondary))
                .frame(minWidth: 36, alignment: .trailing)
            Text(verbatim: line.kind == .hunkHeader || line.kind == .note ? line.text : line.diffText)
                .foregroundStyle(style)
                .fontWeight(line.kind == .added ? .semibold : .regular)
                .strikethrough(line.kind == .removed)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.purrdr(.command))
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .background(isSelected ? AnyShapeStyle(.surfaceMark(.chip)) : AnyShapeStyle(.clear))
        .contentShape(Rectangle())
    }

    private var style: AnyShapeStyle {
        switch line.kind {
        case .added, .context: AnyShapeStyle(.palette(.ink))
        case .removed, .hunkHeader, .note: AnyShapeStyle(.palette(.inkSecondary))
        }
    }

    private var accessibilityText: String {
        let number = line.number.map { String(localized: "Line \($0)") } ?? ""
        let kind: String = switch line.kind {
        case .added: String(localized: "Added")
        case .removed: String(localized: "Removed")
        default: ""
        }
        return [number, kind, line.text].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// 插在行下面的評論卡片;點它再編輯。
private struct ReviewCommentCard: View {
    let comment: GitReviewComment
    let edit: () -> Void

    var body: some View {
        Button(action: edit) {
            VStack(alignment: .leading, spacing: 4) {
                Text(comment.isOutdated
                    ? "Your Comment · Line \(comment.line.number ?? 0) Changed"
                    : "Your Comment · Line \(comment.line.number ?? 0)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.palette(.inkSecondary))
                Text(verbatim: comment.body)
                    .font(.subheadline)
                    .foregroundStyle(.palette(.ink))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .box(RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .accessibilityIdentifier(comment.isOutdated ? "changes.outdated.\(comment.line.id)" : "changes.comment.\(comment.line.id)")
    }
}

/// 寫評論的 sheet:引用那一行，取消／儲存;已有評論時可刪除。
private struct ChangesCommentEditor: View {
    let model: ChangesModel
    let target: EditingComment
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    private var existing: GitReviewComment? {
        target.commentID.flatMap { model.comment(id: $0) } ?? model.comment(on: target.line, in: target.path)
    }

    private func save(_ body: String) {
        if let existing {
            model.updateComment(id: existing.id, body: body)
        } else {
            model.setComment(body, on: target.line, in: target.path)
        }
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Text(verbatim: target.line.diffText)
                            .font(.purrdr(.command))
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                    Section {
                        TextField("Comment", text: $text, axis: .vertical)
                            .inputFieldTint()
                            .lineLimit(3...10)
                            .focused($focused)
                            .accessibilityIdentifier("changes.comment.field")
                    }
                    if existing != nil {
                        Section {
                            Button("Delete Comment", role: .destructive) {
                                save("")
                            }
                            .destructiveListAction()
                            .accessibilityIdentifier("changes.comment.delete")
                        }
                    }
                }
                .listRow()
            }
            .appGroupedList()
            .navigationTitle(Text("Line \(target.line.number ?? 0)"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar()
                ModalConfirmToolbar(
                    title: "Save", identifier: "changes.comment.save",
                    isEnabled: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    save(text)
                }
            }
        }
        .appSheet(detents: [.medium, .large])
        .onAppear {
            text = existing?.body ?? ""
            focused = true
        }
    }
}

/// 底部送出列與送出前的重新確認(#1723):先重新讀取有評論的差異,沒事就送;有問題的開 sheet 讓使用者決定。
/// 離開這一頁就取消確認,評論留著。
private struct ChangesReviewSending: ViewModifier {
    let model: ChangesModel
    let submit: (ChangesModel.PreparedReview) -> Void
    @State private var showsProblems = false
    /// sheet 收掉後才送:送出會把變更頁退掉。
    @State private var pendingReview: ChangesModel.PreparedReview?

    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .bottom) { ChangesReviewBar(model: model, send: check) }
            .sheet(isPresented: $showsProblems, onDismiss: {
                if let pendingReview { submit(pendingReview) }
                pendingReview = nil
            }) {
                ChangesRecheckSheet(model: model) { review in
                    pendingReview = review
                    showsProblems = false
                }
                .interruptionTask()
            }
            .onDisappear { model.cancelReview() }
    }

    private func check() {
        if model.isConversationChanged {
            showsProblems = true
            return
        }
        model.startReview { review in
            if let review {
                submit(review)
            } else if !model.flaggedComments.isEmpty || model.isConversationChanged {
                showsProblems = true
            }
        }
    }
}

/// 底部固定列：「N 則評論，共 M 個檔案」與「送出評論」。沒有評論時不顯示;聊天不能送出時停用並說明。
private struct ChangesReviewBar: View {
    let model: ChangesModel
    let send: () -> Void

    var body: some View {
        if model.comments.isEmpty, model.isConversationChanged {
            Text("The conversation has changed. Go back and open the changes again to comment.")
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier("changes.review.conversationChanged")
        } else if !model.comments.isEmpty {
            VStack(spacing: 8) {
                Text("\(model.comments.count) comments in \(model.commentedFileCount) files")
                    .font(.subheadline)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("changes.review.summary")
                Button(action: send) {
                    if model.isConversationChanged {
                        Label("Review Comments", systemImage: "text.bubble")
                    } else {
                        Label(
                            model.isCheckingReview ? "Checking Changes…" : "Send Comments",
                            systemImage: "paperplane.fill")
                    }
                }
                .primaryInlineButton()
                .disabled(!model.isConversationChanged && (!model.canSendReview || model.isCheckingReview))
                .accessibilityIdentifier("changes.review.send")
                if model.isConversationChanged {
                    Text("The conversation has changed, so these comments can’t be sent to it. Copy what you need, or delete them.")
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                } else if !model.canSendReview {
                    Text("You can’t send to this agent right now.")
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}

/// 送出前發現有問題的評論:逐則修改或刪除,或照樣送出(不是主要按鈕);左上關閉就是先不送。
private struct ChangesRecheckSheet: View {
    let model: ChangesModel
    let send: (ChangesModel.PreparedReview) -> Void
    @State private var editing: EditingComment?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if model.isConversationChanged {
                        Section {
                            Text("The conversation has changed, so these comments can’t be sent to it. Copy what you need, or delete them.")
                                .foregroundStyle(.palette(.ink))
                                .accessibilityIdentifier("changes.recheck.conversationChanged")
                        }
                    }
                    ForEach(model.isConversationChanged ? model.comments : model.flaggedComments) { comment in
                        Section {
                            FlaggedCommentRow(comment: comment, readFailure: model.readFailure(of: comment.path))
                            if model.isConversationChanged {
                                Button("Copy") { Clipboard.copy(model.copyText(of: comment)) }
                                    .listAction()
                                    .accessibilityIdentifier("changes.recheck.copy")
                            } else {
                                Button("Edit Comment") { editing = EditingComment(comment) }
                                    .listAction()
                                    .accessibilityIdentifier("changes.recheck.edit")
                            }
                            Button("Delete Comment", role: .destructive) { model.updateComment(id: comment.id, body: "") }
                                .destructiveListAction()
                                .accessibilityIdentifier("changes.recheck.delete")
                        }
                    }
                    if !model.isConversationChanged {
                        Section {
                            Button(model.isCheckingReview ? "Checking Changes…" : "Check Again") {
                                model.startReview { review in
                                    if let review { send(review) }
                                }
                            }
                            .listAction()
                            .disabled(!model.canSendReview || model.isCheckingReview)
                            .accessibilityIdentifier("changes.recheck.retry")
                            Button("Send Anyway") {
                                model.startSendAnyway { review in
                                    if let review { send(review) }
                                }
                            }
                            .listAction()
                            .disabled(!model.canSendReview || model.isCheckingReview)
                            .accessibilityIdentifier("changes.recheck.sendAnyway")
                        }
                    }
                }
                .listRow()
            }
            .appGroupedList()
            .navigationTitle("Check Your Comments")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { SheetCloseToolbar() }
        }
        .appSheet(detents: [.medium, .large])
        .sheet(item: $editing) { target in
            ChangesCommentEditor(model: model, target: target)
                .interruptionTask()
        }
        .onChange(of: model.isConversationChanged ? model.comments.isEmpty : model.flaggedComments.isEmpty) { _, resolved in
            if resolved { dismiss() }
        }
        .onDisappear { model.cancelReview() }
    }
}

/// 一則有問題的評論:位置、當時引用的那一行、評論與原因。
private struct FlaggedCommentRow: View {
    let comment: GitReviewComment
    let readFailure: DisplayedError?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: comment.line.number.map { "\(comment.path):\($0)" } ?? comment.path)
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
            Text(verbatim: comment.line.diffText)
                .font(.purrdr(.command))
                .foregroundStyle(.palette(.inkSecondary))
            Text(verbatim: comment.body)
                .foregroundStyle(.palette(.ink))
            if comment.issue != nil {
                Label(reason, systemImage: "questionmark.circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.palette(.ink))
                    .keepsIconColor()
            }
            if comment.issue == .unreadable, let readFailure {
                ErrorLabel(readFailure.text, area: "Changes", error: readFailure.descriptor)
                    .font(.footnote)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var reason: LocalizedStringKey {
        switch comment.issue {
        case .fileGone: "This file was removed or renamed, or no longer has changes."
        case .unreadable: "Couldn’t check this line again."
        case .lineChanged, nil: "This line changed or is gone."
        }
    }
}
