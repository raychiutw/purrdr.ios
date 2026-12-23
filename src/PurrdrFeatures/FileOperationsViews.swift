import PurrdrCore
import PurrdrDesign
import SwiftUI

// 檔案頁的寫入動作畫面(#1141、spec #1131):列表最上面的動作區、列的選單與滑動、多選、確認、重新命名、新增資料夾與目的地挑選。
// 狀態與規則在 `FileOperationsModel`;這裡只畫。共用的 `FolderBrowserView` 只接三處(動作區、每列修飾、整頁的 presentation)。

/// 列表最上面的一個區段:動作結果與失敗、新增資料夾、選取,多選時的批次動作;唯讀裝置說明為什麼停用。
struct FileOperationsSection: View {
    let operations: FileOperationsModel
    /// 目前列表上看得到的項目名稱(全選用)。
    let visibleNames: [String]

    var body: some View {
        Section {
            if let outcome = operations.outcome { outcomeRows(outcome) }
            if let notice = operations.notice {
                HStack {
                    ErrorLabel(notice.text, area: "FolderBrowser", error: notice.descriptor)
                    Spacer(minLength: 8)
                    Button("Dismiss") { operations.notice = nil }
                        .listAction()
                        .buttonStyle(.borderless)
                }
                .accessibilityIdentifier("files.operations.notice")
            }
            if operations.isWorking {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Working…")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("files.operations.working")
            }
            if operations.isSelecting {
                selectingRows
            } else {
                Button("New Folder", systemImage: "folder.badge.plus") { operations.beginCreateFolder() }
                    .listAction()
                    .disabled(!operations.canAct)
                    .accessibilityIdentifier("files.operations.newFolder")
                Button("Select", systemImage: "checkmark.circle") { operations.beginSelecting() }
                    .listAction()
                    .disabled(!operations.canWrite)
                    .accessibilityIdentifier("files.operations.select")
            }
        } footer: {
            if !operations.canWrite {
                Text("This device is paired read-only, so it can only browse and download files on this host.")
                    .accessibilityIdentifier("files.operations.readOnly")
            }
        }
    }

    @ViewBuilder
    private var selectingRows: some View {
        let count = operations.selection.count
        Text("\(count) Selected")
            .accessibilityIdentifier("files.operations.count")
        Button("Select All", systemImage: "checkmark.circle.fill") { operations.selectAll(visibleNames) }
            .listAction()
            .accessibilityIdentifier("files.operations.selectAll")
        Button("Move…", systemImage: "folder") { operations.beginTransfer(.move, names: operations.selectedNames) }
            .listAction()
            .disabled(count == 0 || !operations.canAct)
            .accessibilityIdentifier("files.operations.move")
        Button("Copy…", systemImage: "doc.on.doc") { operations.beginTransfer(.copy, names: operations.selectedNames) }
            .listAction()
            .disabled(count == 0 || !operations.canAct)
            .accessibilityIdentifier("files.operations.copy")
        Button("Delete…", systemImage: "trash", role: .destructive) { operations.requestDelete(operations.selectedNames) }
            .destructiveListAction()
            .disabled(count == 0 || !operations.canAct)
            .accessibilityIdentifier("files.operations.delete")
        Button("Done", systemImage: "xmark.circle") { operations.endSelecting() }
            .listAction()
            .accessibilityIdentifier("files.operations.done")
    }

    @ViewBuilder
    private func outcomeRows(_ outcome: FileOperationsModel.Outcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(outcome.headline)
                    .font(.headline)
                Spacer(minLength: 8)
                Button("Dismiss") { operations.outcome = nil }
                    .listAction()
                    .buttonStyle(.borderless)
            }
            ForEach(outcome.failures) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: failure.name)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(verbatim: failure.message)
                        .font(.subheadline)
                        .foregroundStyle(.palette(.inkSecondary))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("files.operations.outcome")
    }
}

extension FileOperationsModel.Outcome {
    /// 結果的標題:全部成功是一句完成,有失敗時說成功幾項、哪幾項沒完成。
    var headline: LocalizedStringKey {
        if failures.isEmpty {
            switch action {
            case .deleted: "Deleted \(succeeded) items."
            case .moved: "Moved \(succeeded) items."
            case .copied: "Copied \(succeeded) items."
            case .renamed: "Renamed."
            case .createdFolder: "Folder created."
            }
        } else {
            "\(succeeded) done, \(failures.count) couldn’t be finished:"
        }
    }
}

extension View {
    /// 一個項目列的寫入動作:長按選單、滑動、多選時的勾選。沒有寫入能力(`nil`)時原樣。
    @ViewBuilder
    func fileRowOperations(_ operations: FileOperationsModel?, entry: FolderEntry, edit: (@MainActor () -> Void)? = nil) -> some View {
        if let operations {
            modifier(FileRowOperations(operations: operations, entry: entry, edit: edit))
        } else {
            self
        }
    }

    /// 整頁的寫入動作 presentation(刪除確認、重新命名、新增資料夾、目的地挑選)。
    @ViewBuilder
    func fileOperationsPresentations(_ operations: FileOperationsModel?) -> some View {
        if let operations {
            modifier(FileOperationsPresentations(operations: operations))
        } else {
            self
        }
    }
}

private struct FileRowOperations: ViewModifier {
    let operations: FileOperationsModel
    let entry: FolderEntry
    /// 文字檔編輯(#1140)的入口;不能編輯的列是 `nil`。
    let edit: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        let selecting = operations.isSelecting
        let selected = operations.isSelected(entry.name)
        content
            .safeAreaInset(edge: .trailing, spacing: 8) {
                if selecting && selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.palette(.ink))
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if selecting {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { operations.toggle(entry.name) }
                }
            }
            .accessibilityAddTraits(selecting && selected ? .isSelected : [])
            .accessibilityActions {
                if selecting {
                    Button(selected ? LocalizedStringKey("Deselect") : LocalizedStringKey("Select")) { operations.toggle(entry.name) } // listAction:exempt VoiceOver 自訂動作,不是畫面上的清單動作列
                }
            }
            .contextMenu {
                if !selecting {
                    if let edit {
                        Button("Edit", systemImage: "square.and.pencil", action: edit)
                            .accessibilityIdentifier("files.edit.\(entry.name)")
                    }
                    Button("Rename", systemImage: "pencil") { operations.beginRename(entry.name) }
                        .disabled(!operations.canAct)
                    Button("Move…", systemImage: "folder") { operations.beginTransfer(.move, names: [entry.name]) }
                        .disabled(!operations.canAct)
                    Button("Copy…", systemImage: "doc.on.doc") { operations.beginTransfer(.copy, names: [entry.name]) }
                        .disabled(!operations.canAct)
                    Button("Select", systemImage: "checkmark.circle") {
                        operations.beginSelecting()
                        operations.toggle(entry.name)
                    }
                    .disabled(!operations.canWrite)
                    Button("Delete…", systemImage: "trash", role: .destructive) { operations.requestDelete([entry.name]) }
                        .disabled(!operations.canAct)
                }
            }
            .swipeActions(edge: .trailing) {
                if !selecting && operations.canAct {
                    Button("Delete…", systemImage: "trash") { operations.requestDelete([entry.name]) }
                        .redSwipeAction()
                    Button("Rename", systemImage: "pencil") { operations.beginRename(entry.name) }
                        .tint(.palette(.swipeNeutral))
                }
            }
    }
}

private struct FileOperationsPresentations: ViewModifier {
    @Bindable var operations: FileOperationsModel

    func body(content: Content) -> some View {
        content
            .alert(deleteTitle, isPresented: deleteIsPresented) {
                // 關閉由按鈕自己處理(取消、確認):系統收掉 alert 時不清狀態,否則確認的 Task 會讀到已清掉的步驟。
                Button("Cancel", role: .cancel) { operations.cancelDelete() }
                Button("Delete Permanently", role: .destructive) { Task { await operations.confirmDelete() } }
            } message: {
                deleteMessage
            }
            .sheet(isPresented: renameIsPresented) { RenameSheet(operations: operations).interruptionTask() }
            .sheet(isPresented: folderIsPresented) { NewFolderSheet(operations: operations).interruptionTask() }
            .sheet(isPresented: transferIsPresented) {
                if let transfer = operations.transfer {
                    DestinationPickerSheet(operations: operations, kind: transfer.kind, picker: transfer.picker)
                        .interruptionTask()
                }
            }
    }

    private var deleteIsPresented: Binding<Bool> {
        Binding(get: { operations.deleteStep != nil }, set: { _ in })
    }

    private var renameIsPresented: Binding<Bool> {
        Binding(get: { operations.renaming != nil }, set: { if !$0 { operations.cancelRename() } })
    }

    private var folderIsPresented: Binding<Bool> {
        Binding(get: { operations.isCreatingFolder }, set: { if !$0 { operations.cancelCreateFolder() } })
    }

    private var transferIsPresented: Binding<Bool> {
        Binding(get: { operations.transfer != nil }, set: { if !$0 { operations.cancelTransfer() } })
    }

    private var deleteTitle: LocalizedStringKey {
        switch operations.deleteStep {
        case .confirm(let names):
            names.count == 1 ? "Delete “\(names[0])” Permanently?" : "Delete \(names.count) Items Permanently?"
        case .confirmFolders: "Delete Everything Inside?"
        case nil: "Delete Permanently?"
        }
    }

    @ViewBuilder
    private var deleteMessage: some View {
        switch operations.deleteStep {
        case .confirmFolders(_, let preview):
            Text("This permanently deletes \(preview.files) files and \(preview.directories) folders. This can’t be undone.")
        default:
            Text("This can’t be undone. Nothing goes to a trash on the host.")
        }
    }
}

/// 重新命名(一個名稱欄位,即時說明不能用的原因)。
private struct RenameSheet: View {
    let operations: FileOperationsModel
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Name", text: draft)
                            .focused($focused)
                            .inputFieldTint()
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .submitLabel(.done)
                            .onSubmit { save() }
                            .accessibilityIdentifier("files.rename.field")
                    } footer: {
                        if let problem = operations.renameProblem, problem != .unchanged {
                            Text(problem.message)
                                .foregroundStyle(Color.palette(.destructive))
                                .accessibilityIdentifier("files.rename.problem")
                        }
                    }
            
                }
                .listRow()
            }
            .appSheetList()
            .navigationTitle("Rename")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar(identifier: "files.rename.close") { operations.cancelRename() }
                ModalConfirmToolbar(
                    title: "Rename", identifier: "files.rename.save", isEnabled: operations.renameProblem == nil && !operations.isWorking
                ) { save() }
            }
            .onAppear { focused = true }
        }
        .appSheet(detents: [.medium])
    }

    private var draft: Binding<String> {
        Binding(get: { operations.renaming?.draft ?? "" }, set: { operations.renaming?.draft = $0 })
    }

    private func save() { Task { await operations.commitRename() } }
}

/// 新增資料夾(建在目前的資料夾裡)。
private struct NewFolderSheet: View {
    @Bindable var operations: FileOperationsModel
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Folder Name", text: $operations.folderName)
                            .focused($focused)
                            .inputFieldTint()
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .submitLabel(.done)
                            .onSubmit { save() }
                            .accessibilityIdentifier("files.newFolder.field")
                    } footer: {
                        if let problem = operations.folderNameProblem, problem != .empty {
                            Text(problem.message)
                                .foregroundStyle(Color.palette(.destructive))
                                .accessibilityIdentifier("files.newFolder.problem")
                        }
                    }
            
                }
                .listRow()
            }
            .appSheetList()
            .navigationTitle("New Folder")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar(identifier: "files.newFolder.close") { operations.cancelCreateFolder() }
                ModalConfirmToolbar(
                    title: "Create", identifier: "files.newFolder.save",
                    isEnabled: operations.folderNameProblem == nil && !operations.isWorking
                ) { save() }
            }
            .onAppear { focused = true }
        }
        .appSheet(detents: [.medium])
    }

    private func save() { Task { await operations.commitCreateFolder() } }
}

/// 移動與複製的目的地:只列允許的根目錄與其中的資料夾;確認鈕寫明動作與目的地。
private struct DestinationPickerSheet: View {
    let operations: FileOperationsModel
    let kind: FileOperationsModel.Kind
    let picker: FileDestinationPickerModel

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if let problem = operations.transferProblem {
                        Section {
                            Text(problem)
                                .foregroundStyle(Color.palette(.destructive))
                                .accessibilityIdentifier("files.destination.problem")
                        }
                    }
                    switch picker.phase {
                    case .loading:
                        Section { ProgressView().frame(maxWidth: .infinity) }
                            .accessibilityIdentifier("files.destination.loading")
                    case .failed(let message):
                        Section {
                            Text(verbatim: message)
                            Button("Try Again") { Task { await picker.load() } }
                                .listAction()
                        }
                    case .roots(let roots):
                        Section {
                            ForEach(roots, id: \.path) { root in
                                Button { Task { await picker.open(root: root) } } label: {
                                    Label { Text(verbatim: root.path) } icon: { Image(systemName: "externaldrive") }
                                        .frame(minHeight: 44)
                                }
                                .listAction()
                                .accessibilityIdentifier("files.destination.root.\(root.path)")
                            }
                        } header: {
                            Text("Allowed Folders")
                        }
                    case .folders(let folders):
                        Section {
                            Button { Task { await picker.goUp() } } label: {
                                Label("Up One Level", systemImage: "arrow.up.left").frame(minHeight: 44)
                            }
                            .listAction()
                            .accessibilityIdentifier("files.destination.up")
                            ForEach(folders, id: \.self) { name in
                                Button { Task { await picker.open(name) } } label: {
                                    Label { Text(verbatim: name) } icon: { Image(systemName: "folder.fill") }
                                        .frame(minHeight: 44)
                                }
                                .listAction()
                                .accessibilityIdentifier("files.destination.folder.\(name)")
                            }
                        } footer: {
                            if folders.isEmpty { Text("There are no folders inside this one.") }
                        }
                    }
            
                }
                .listRow()
            }
            .appGroupedList()
            .navigationTitle(Text(verbatim: picker.title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar(identifier: "files.destination.close") { operations.cancelTransfer() }
                ModalConfirmToolbar(
                    title: kind == .move ? LocalizedStringKey("Move Here") : LocalizedStringKey("Copy Here"), identifier: "files.destination.confirm",
                    isEnabled: picker.canChoose && operations.transferProblem == nil && !operations.isWorking
                ) { Task { await operations.confirmTransfer() } }
            }
            .task { await picker.load() }
        }
    }
}

extension FolderBrowserModel {
    /// 這一列的文字編輯入口(#1140):併進寫入動作的長按選單(兩個 `contextMenu` 不會合併);不能編輯的列是 `nil`。
    func editAction(for entry: FolderEntry) -> (@MainActor () -> Void)? {
        guard let coordinator = textEditing, coordinator.offersEdit(entry), let path = filePath(for: entry) else { return nil }
        return { [self] in
            coordinator.edit(path: path, size: entry.size, download: { self.startDownload(entry) }, onSaved: { await self.load() })
        }
    }
}
