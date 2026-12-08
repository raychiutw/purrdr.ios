import PurrdrCore
import SwiftUI

/// 檔案頁的文字檔編輯入口(#1140):列的長按選單「Edit」與編輯器 sheet。兩處在檔案頁只各接一行。
extension View {
    /// 檔案列的長按選單:一般檔案、非唯讀裝置才有「Edit」。
    func textEditMenu(_ entry: FolderEntry, in model: FolderBrowserModel) -> some View {
        modifier(TextEditMenu(entry: entry, model: model))
    }

    /// 文字檔編輯器的 sheet。
    func textEditingSheet(_ model: FolderBrowserModel) -> some View {
        modifier(TextEditingSheet(model: model))
    }
}

private struct TextEditMenu: ViewModifier {
    let entry: FolderEntry
    let model: FolderBrowserModel

    func body(content: Content) -> some View {
        if let coordinator = model.textEditing, coordinator.offersEdit(entry), let path = model.filePath(for: entry) {
            content.contextMenu {
                Button("Edit", systemImage: "square.and.pencil") {
                    coordinator.edit(
                        path: path, size: entry.size, download: { model.startPreview(entry) }, onSaved: { await model.load() })
                }
                .accessibilityIdentifier("files.edit.\(entry.name)")
            }
        } else {
            content
        }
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
                TextEditorView(model: editor, onDownload: { coordinator.download?() }, onClose: { coordinator.editing = nil })
            }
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
        .confirmationDialog("Discard your changes?", isPresented: $showsDiscardConfirmation, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { onClose() }
        }
        .confirmationDialog("Reload and discard your changes?", isPresented: $showsReloadConfirmation, titleVisibility: .visible) {
            Button("Reload", role: .destructive) { Task { await model.reloadAfterConflict() } }
        } message: {
            Text("Your edits will be replaced by what’s on the host now.")
        }
        .alert("Save as a New File", isPresented: $showsSaveAs) {
            TextField("File name", text: $saveAsName)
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
            .accessibilityIdentifier("files.editor.downloadOnly")
        case .ready:
            VStack(spacing: 0) {
                banners
                TextEditor(text: $model.text)
                    .font(.system(.body, design: .monospaced))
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
                .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .accessibilityIdentifier("files.editor.saved")
        }
    }
}
