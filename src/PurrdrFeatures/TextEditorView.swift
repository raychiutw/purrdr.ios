import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 檔案頁的文字檔編輯入口(#1140):編輯器 sheet(「Edit」在列的長按選單,見 `FolderBrowserModel.editAction`)。
extension View {
    /// 文字檔編輯器的 sheet。
    func textEditingSheet(_ model: FolderBrowserModel) -> some View {
        modifier(TextEditingSheet(model: model))
    }
}

private struct TextEditingSheet: ViewModifier {
    let model: FolderBrowserModel

    func body(content: Content) -> some View {
        if let coordinator = model.textEditing {
            Presenter(coordinator: coordinator, content: content)
        } else {
            content
        }
    }

    private struct Presenter: View {
        @Bindable var coordinator: TextEditingCoordinator
        let content: Content

        var body: some View {
            content.sheet(item: $coordinator.editing) { editor in
                TextEditorView(model: editor, onDownload: download, onClose: { coordinator.editing = nil })
                    .interruptionTask()
            }
        }

        /// 只能下載(超過 1 MiB 或不是 UTF-8):先開始下載、再收起編輯器,下載完成的分享面板才不會和編輯器 sheet 搶著呈現。
        private func download() {
            coordinator.download?()
            coordinator.editing = nil
        }
    }
}

/// 純文字等寬編輯器:沒有語法上色與行號。
struct TextEditorView: View {
    let model: TextFileEditorModel
    let onDownload: () -> Void
    let onClose: () -> Void
    @State private var showsDiscardConfirmation = false
    @State private var showsReloadConfirmation = false
    @State private var showsSaveAs = false
    @State private var saveAsName = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            content
                .navigationTitle(Text(verbatim: model.name))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            if model.hasUnsavedChanges { showsDiscardConfirmation = true } else { onClose() }
                        }
                        .accessibilityIdentifier("files.editor.close")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if model.isSaving {
                            ProgressView()
                        } else {
                            Button("Save") { Task { await model.save() } }
                                .disabled(!model.canSave)
                                .accessibilityIdentifier("files.editor.save")
                        }
                    }
                }
        }
        .interactiveDismissDisabled(model.hasUnsavedChanges)
        .task { await model.load() }
        // confirmationDialog:anchor 由工具列的「Close」觸發(工具列按鈕不能掛對話框),且與「Reload」共用同一個 sheet
        .confirmationDialog("Discard your changes?", isPresented: $showsDiscardConfirmation, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { onClose() }
        }
        // confirmationDialog:anchor 由頁內衝突橫幅的「Reload」觸發,橫幅在 switch 分支內,對話框掛在整個編輯器上才不隨分支消失
        .confirmationDialog("Reload and discard your changes?", isPresented: $showsReloadConfirmation, titleVisibility: .visible) {
            Button("Reload", role: .destructive) { Task { await model.reloadAfterConflict() } }
        } message: {
            Text("Your edits will be replaced by what’s on the host now.")
        }
        .alert("Save as a New File", isPresented: $showsSaveAs) {
            TextField("File name", text: $saveAsName)
                .inputFieldTint()
            Button("Save") { Task { await model.saveAs(name: saveAsName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var content: some View {
        @Bindable var model = model
        switch model.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            VStack(spacing: 12) {
                ErrorLabel(error.text, area: "TextFileEditor", error: error.descriptor)
                Button("Try Again") { Task { await model.load() } }
                    .primaryInlineButton()
                    .accessibilityIdentifier("files.editor.retry")
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .tooLarge, .notUTF8:
            ContentUnavailableView {
                Label("Can’t Edit This File", systemImage: "doc")
            } description: {
                Text(verbatim: model.downloadOnlyReason ?? "")
            } actions: {
                Button("Download") { onDownload() }
                    .primaryInlineButton()
                    .accessibilityIdentifier("files.editor.download")
            }
            .emptyStateLabels()
            .accessibilityIdentifier("files.editor.downloadOnly")
            .scrollableEmptyState()
        case .ready:
            VStack(spacing: 0) {
                banners
                TextEditor(text: $model.text)
                    .font(.purrdr(.codeBlock))
                    .inputFieldTint()
                    .disabled(!model.canEdit)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("files.editor.text")
            }
        }
    }

    @ViewBuilder
    private var banners: some View {
        if model.isReadOnlyDevice {
            Text("This device can only view files, so you can’t make changes.")
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .accessibilityIdentifier("files.editor.readOnly")
        }
        if model.conflict != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("This file was changed on the host while you were editing. Your changes haven’t been saved.")
                HStack {
                    Button("Reload") { showsReloadConfirmation = true }
                        .secondaryInlineButton(size: .compact)
                        .accessibilityIdentifier("files.editor.conflict.reload")
                    Button("Save as…") {
                        saveAsName = model.suggestedSaveAsName
                        showsSaveAs = true
                    }
                    .secondaryInlineButton(size: .compact)
                    .accessibilityIdentifier("files.editor.conflict.saveAs")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .accessibilityIdentifier("files.editor.conflict")
        }
        if let notice = model.notice {
            HStack {
                ErrorLabel(notice.text, area: "TextFileEditor", error: notice.descriptor)
                Spacer(minLength: 8)
                Button("Dismiss") { model.notice = nil }
                    .secondaryInlineButton(size: .compact)
            }
            .padding(.horizontal)
            .accessibilityIdentifier("files.editor.notice")
        }
        if let saved = model.savedMessage, !model.hasUnsavedChanges {
            Text(verbatim: saved)
                .font(.footnote)
                .foregroundStyle(.palette(.inkSecondary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .accessibilityIdentifier("files.editor.saved")
        }
    }
}
