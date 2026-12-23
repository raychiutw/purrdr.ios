import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import PurrdrSSH
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// 檔案瀏覽中一層資料夾的路由(#620):點資料夾 push 一層,路徑是那一層的資料夾。
struct FolderRoute: Hashable {
    var path: String
}

/// 檔案瀏覽(行為規格 F13):檔案 tab 的頁面。第一層是共用頂列(#500):大標題「檔案」、右側 [電腦圖示｜＋](電腦圖示選看哪台主機、
/// 「＋」上傳到這裡)與頭像;搜尋欄篩目前資料夾的項目。點資料夾 push 下一層(#620,spec #612):左上系統「<」回上一層、
/// 保留 tab bar,每層的大標題是資料夾名稱,右上「＋」上傳到那一層。列表最上面的路徑麵包屑(#273)留著當快速跳層。
/// 資料夾在前,點資料夾或 symlink 打開,檔案只顯示大小與修改時間;下拉重新整理。
struct FolderBrowserView: View {
    enum Level {
        /// 檔案 tab 的第一層(家目錄):完整的第一階頂列。
        case root(hostPicker: HostPickerModel, actions: TabTopBarActions)
        /// push 進來的下一層:系統返回鈕、資料夾名稱大標題。
        case pushed
    }

    let model: FolderBrowserModel
    let level: Level
    /// 導覽路徑(第一層之後每一層一個 `FolderRoute`)。
    @Binding var path: [FolderRoute]
    /// 第一層(家目錄)的路徑:點麵包屑的這一段就是清空導覽路徑。
    let rootPath: String?
    @State private var importing = false
    @State private var showsAllowedFolders = false
    @Environment(\.fileUploadSource) private var fileUploadSource
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = model
        page
            .quickLookPreview($model.previewFile)
            .fileTransfer(model.transfer)
            .textEditingSheet(model)
            .sheet(isPresented: $showsAllowedFolders) { AllowedFoldersView(model: model).interruptionTask() }
            .fileOperationsPresentations(model.fileOperations)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
                guard case .success(let url) = result else { return }
                Task { await model.upload(fileAt: url) }
            }
            .task {
                if case .loaded = model.phase { return }
                await model.load()
            }
    }

    @ViewBuilder
    private var page: some View {
        switch level {
        case .root(let hostPicker, let actions):
            content.topBarPage(topBarContent(hostPicker: hostPicker, actions: actions))
        case .pushed:
            @Bindable var model = model
            content
                .appPageContentWidth()
                .background(.surfaceMark(.pageMargin))
                .navigationTitle(Text(verbatim: model.title))
                .hidesCollapsedTitle()
                #if os(iOS)
                .navigationBarTitleDisplayMode(.large)
                #endif
                .toolbar {
                    ToolbarItem(placement: Self.uploadPlacement) { uploadControl }
                }
                .searchable(text: $model.query, placement: Self.searchPlacement, prompt: Text("Search"))
                .searchFocused($searchFocused)
        }
    }

    private static var uploadPlacement: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }

    /// 搜尋欄放在導覽列大標題下面,往下滑時由系統收合(同第一階頂列)。
    private static var searchPlacement: SearchFieldPlacement {
        #if os(iOS)
        .navigationBarDrawer(displayMode: .always)
        #else
        .automatic
        #endif
    }

    private func topBarContent(hostPicker: HostPickerModel, actions: TabTopBarActions) -> TopBarContent {
        @Bindable var model = model
        return TopBarContent(
            tab: .files, title: "Files",
            hostScope: .selected(hostName: hostPicker.selectedOption?.name),
            hostMenu: AnyView(HostSelectionMenu(model: hostPicker, addHost: actions.addHost)),
            hostIdentifier: "files.host",
            plus: AnyView(uploadControl),
            search: TopBarContent.Search(text: $model.query, focus: $searchFocused, identifier: "files.search"))
    }

    @ViewBuilder
    private var uploadControl: some View {
        if let name = model.uploading ?? model.transfer.uploadingName {
            ProgressView()
                .accessibilityLabel(Text("Uploading \(name)"))
                .accessibilityIdentifier("files.uploading")
        } else {
            TopBarPlusButton(title: "Upload File", identifier: "files.upload") { startUpload() }
                .disabled(model.path == nil || model.transfer.isBusy)
        }
    }

    /// 開文件挑選器上傳;UI 測試(`-uiTestingSimulatedFileUpload`)改為直接上傳一個與家目錄已有項目同名的檔案(挑選器在另一個行程,XCUITest 操作不了)。
    private func startUpload() {
        switch fileUploadSource {
        case .system: importing = true
        case .simulated: Task { await model.upload(Data("demo".utf8), named: FileUploadSource.simulatedFileName) }
        }
    }

    /// 路徑麵包屑(#273):列表最上面、第一個區段的標頭,每段可點跳到那一層(退回已經 push 的那一層,或推入沒走過的那一層)。
    @ViewBuilder
    private var breadcrumbBar: some View {
        if !model.breadcrumbs.isEmpty {
            FolderBreadcrumbBar(crumbs: model.breadcrumbs) { crumb in jump(to: crumb) }
                .frame(height: 44)
                .textCase(nil)
                .listRowInsets(EdgeInsets())
        }
    }

    private func jump(to crumb: FolderBreadcrumb) {
        guard crumb.path != model.path else { return }
        if crumb.path == rootPath {
            path = []
        } else if let index = path.firstIndex(where: { $0.path == crumb.path }) {
            path = Array(path[...index])
        } else {
            path.append(FolderRoute(path: crumb.path))
        }
    }


    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            // 第一次列這個資料夾:同形狀的列骨架,列數取上次的數量(#496)。
            List {
                Group {
                    Section {
                        FolderSkeletonRows(count: model.loadingRowCount, identifier: "files.loading")
                    } header: { breadcrumbBar }
            
                }
                .listRow()
            }
            .appGroupedList()
        case .failed(let message):
            List {
                Group {
                    Section { EmptyView() } header: { breadcrumbBar }
                    ContentUnavailableView {
                        Label("Can’t Show This Folder", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message.text)
                    } actions: {
                        Button("Try Again") { Task { await model.load() } }
                            .primaryInlineButton()
                            .accessibilityIdentifier("files.retry")
                    }
                    .emptyStateLabels()
                    .accessibilityIdentifier("files.error")
                    .frame(maxWidth: .infinity)
                    .clearRow()
                    .listRowSeparator(.hidden)
            
                }
                .listRow()
            }
            .appGroupedList()
        case .outOfScope:
            List {
                Group {
                    Section { EmptyView() } header: { breadcrumbBar }
                    ContentUnavailableView {
                        Label("Can’t Open This Folder", systemImage: "lock")
                    } description: {
                        Text("This folder is outside the folders you allowed for file management.")
                    } actions: {
                        if model.offersAllowedFolders {
                            Button("Show Allowed Folders") { showsAllowedFolders = true }
                                .primaryInlineButton()
                                .accessibilityIdentifier("files.outOfScope.showAllowed")
                        }
                    }
                    .emptyStateLabels()
                    .accessibilityIdentifier("files.outOfScope")
                    .frame(maxWidth: .infinity)
                    .clearRow()
                    .listRowSeparator(.hidden)
            
                }
                .listRow()
            }
            .appGroupedList()
        case .loaded(let listing):
            List {
                Group {
                    if let notice = model.notice {
                        // 上傳失敗不彈 alert(#625):顯示在列表最上面,可關閉。
                        Section {
                            HStack {
                                ErrorLabel(notice.text, area: "FolderBrowser", error: notice.descriptor)
                                Spacer(minLength: 8)
                                Button("Dismiss") { model.notice = nil }
                                    .listAction()
                                    .buttonStyle(.borderless)
                            }
                            .accessibilityIdentifier("files.uploadNotice")
                        }
                    }
                    if let renamed = model.renamedUpload {
                        Section {
                            HStack {
                                Text("Saved as “\(renamed)” because a file with the same name was already there.")
                                Spacer(minLength: 8)
                                Button("Dismiss") { model.renamedUpload = nil }
                                    .listAction()
                                    .buttonStyle(.borderless)
                            }
                            .accessibilityIdentifier("files.renamedNotice")
                        }
                    }
                    Section { controls }
                    if let operations = model.fileOperations {
                        FileOperationsSection(operations: operations, visibleNames: model.visibleEntries.map(\.name))
                    }
                    if let name = model.previewing {
                        Section { previewProgress(name: name) }
                    }
                    Section {
                        ForEach(model.visibleEntries, id: \.name) { entry in
                            FolderEntryRow(
                                entry: entry, route: model.childPath(for: entry).map { FolderRoute(path: $0) },
                                onSelect: model.canPreview(entry) ? { model.startPreview(entry) } : nil,
                                isBusy: model.previewing == entry.name)
                                // 長按選單只能有一個 `contextMenu`:文字編輯的「Edit」(#1140)併進寫入動作的選單。
                                .fileRowOperations(model.fileOperations, entry: entry, edit: model.editAction(for: entry))
                                .fileDownloadAction(model, entry: entry)
                        }
                    } header: { breadcrumbBar }
                    if model.hasMore { loadMoreSection }
                    if listing.entries.isEmpty {
                        ContentUnavailableView("This Folder Is Empty", systemImage: "folder")
                            .emptyStateLabels()
                            .accessibilityIdentifier("files.empty")
                            .frame(maxWidth: .infinity)
                            .clearRow()
                            .listRowSeparator(.hidden)
                    } else if model.visibleEntries.isEmpty {
                        ContentUnavailableView.search(text: model.query)
                            .emptyStateLabels()
                            .accessibilityIdentifier("files.noResults")
                            .frame(maxWidth: .infinity)
                            .clearRow()
                            .listRowSeparator(.hidden)
                    }
            
                }
                .listRow()
            }
            .appGroupedList()
            .refreshable { await model.load() }
            .accessibilityIdentifier("files.list")
        }
    }
}

extension FolderBrowserView {
    /// 排序與允許的根目錄(列表最上面一列):資料夾永遠在前;搜尋只看已載入的項目。
    @ViewBuilder
    fileprivate var controls: some View {
        HStack {
            Menu {
                ForEach(FolderBrowserModel.SortKey.allCases, id: \.self) { key in
                    Button { // listAction:exempt 排序選單的項目,選單是系統畫的、不吃 List 的 tint
                        model.sort(by: key)
                    } label: {
                        if model.sortKey == key {
                            Label(key.title, systemImage: model.sortAscending ? "chevron.up" : "chevron.down")
                        } else {
                            Text(key.title)
                        }
                    }
                    .accessibilityIdentifier("files.sort.\(key.rawValue)")
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .listAction()
            .accessibilityIdentifier("files.sort")
            Spacer(minLength: 8)
            if model.offersAllowedFolders {
                Button("Allowed Folders", systemImage: "folder.badge.gearshape") { showsAllowedFolders = true }
                    .listAction()
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("files.allowedFolders")
            }
        }
        .frame(minHeight: 44)
    }

    /// 預覽的檔案下載中:進度與取消。
    fileprivate func previewProgress(name: String) -> some View {
        HStack {
            if let progress = model.previewProgress, progress.total > 0 {
                ProgressView(value: Double(progress.received), total: Double(progress.total))
                    .frame(maxWidth: 80)
            } else {
                ProgressView()
            }
            Text("Preparing “\(name)”…")
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button("Cancel") { model.cancelPreview() }
                .listAction()
                .buttonStyle(.borderless)
                .accessibilityIdentifier("files.preview.cancel")
        }
        .accessibilityIdentifier("files.preview.progress")
    }

    /// 還有下一頁:捲到這裡自動載入(沒在搜尋時),也可以手動點;搜尋時說明只搜得到已載入的項目。
    fileprivate var loadMoreSection: some View {
        Section {
            Button {
                Task { await model.loadMore() }
            } label: {
                if model.isLoadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Load More")
                }
            }
            .listAction()
            .disabled(model.isLoadingMore)
            .accessibilityIdentifier("files.loadMore")
            .onAppear {
                if !model.isSearching { Task { await model.loadMore() } }
            }
        } footer: {
            if model.searchIsPartial {
                Text("Search only covers the items loaded so far.")
                    .accessibilityIdentifier("files.searchPartial")
            }
        }
    }
}

extension FolderBrowserModel.SortKey {
    fileprivate var title: LocalizedStringKey {
        switch self {
        case .name: "Name"
        case .modified: "Date Modified"
        case .size: "Size"
        }
    }
}

/// 一個項目:圖示、名稱、檔案的大小與修改時間。資料夾與 symlink 是系統 `NavigationLink`(列尾的 > 與按壓態都由系統給),
/// `route` 是點了往下推的導覽值;沒有 route(檔案、不能打開的項目、骨架)就是不能點的列。
struct FolderEntryRow<Route: Hashable>: View {
    let entry: FolderEntry
    /// UI 測試的識別字開頭(檔案頁 `files.row.`、新增聊天的資料夾瀏覽 `folderPicker.row.`)。
    var identifierPrefix = "files.row."
    let route: Route?
    /// 點檔案(預覽);沒有時檔案列不能點。
    var onSelect: (() -> Void)?
    /// 這一列正在處理(預覽下載中):列尾顯示轉圈。
    var isBusy = false

    var body: some View {
        if (entry.kind == .folder || entry.kind == .symlink), let route {
            NavigationLink(value: route) { FolderEntryLabel(entry: entry) }
                .accessibilityIdentifier("\(identifierPrefix)\(entry.name)")
        } else if entry.kind == .file, let onSelect {
            Button(action: onSelect) {
                HStack {
                    FolderEntryLabel(entry: entry)
                    if isBusy { ProgressView() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressableRow())
            .accessibilityIdentifier("\(identifierPrefix)\(entry.name)")
        } else {
            FolderEntryLabel(entry: entry)
                .accessibilityIdentifier("\(identifierPrefix)\(entry.name)")
        }
    }
}

/// 資料夾列的內容(圖示、名稱、大小與修改時間);檔案頁與新增聊天的資料夾瀏覽共用。
struct FolderEntryLabel: View {
    let entry: FolderEntry

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                    .foregroundStyle(.palette(.ink))
                    .lineLimit(2)
                    .truncationMode(.middle)
                if let detail {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(entry.kind == .folder ? AnyShapeStyle(.palette(.accentText)) : AnyShapeStyle(.palette(.inkSecondary)))
                .accessibilityLabel(kindLabel)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch entry.kind {
        case .folder: "folder.fill"
        case .file: AgentFileKind(fileExtension: (entry.name as NSString).pathExtension.lowercased()) == .image ? "photo" : "doc"
        case .symlink: "arrow.up.forward.square"
        case .other: "questionmark.square.dashed"
        }
    }

    private var kindLabel: Text {
        switch entry.kind {
        case .folder: Text("Folder")
        case .file: Text("File")
        case .symlink: Text("Link")
        case .other: Text("Other")
        }
    }

    private var detail: String? {
        let date = entry.modified.flatMap { components -> String? in
            guard let date = Calendar.current.date(from: components) else { return nil }
            return date.formatted(date: .abbreviated, time: components.hour == nil ? .omitted : .shortened)
        }
        switch entry.kind {
        case .file:
            return [entry.size.formatted(.byteCount(style: .file)), date].compactMap { $0 }.joined(separator: " · ")
        default:
            return date
        }
    }
}

/// 檔案頁的路徑麵包屑(#273,原型 purrdr-screens 定案版:「~ › Projects › ledger」):可橫捲，捲到最後一段。
/// 每段是以資料夾命名的按鈕(VoiceOver 可以逐層往上);最後一段是目前的資料夾，不能點。
struct FolderBreadcrumbBar: View {
    let crumbs: [FolderBreadcrumb]
    /// UI 測試的識別字開頭(檔案頁 `files.crumb.`、資料夾瀏覽 `folderPicker.crumb.`)。
    var identifierPrefix = "files.crumb."
    let go: (FolderBreadcrumb) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(crumbs.enumerated()), id: \.element) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.forward")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.palette(.inkSecondary))
                                .accessibilityHidden(true)
                        }
                        let isCurrent = index == crumbs.count - 1
                        Button { go(crumb) } label: {
                            Text(verbatim: crumb.title)
                                .fontWeight(isCurrent ? .semibold : .regular)
                                .foregroundStyle(isCurrent ? AnyShapeStyle(.palette(.ink)) : AnyShapeStyle(.palette(.inkSecondary)))
                                .frame(minHeight: 44)
                                .padding(.horizontal, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressableRow(cornerRadius: 8))
                        .disabled(isCurrent)
                        .accessibilityLabel(crumb.isHome ? Text("Home Folder") : Text(verbatim: crumb.title))
                        .accessibilityIdentifier("\(identifierPrefix)\(index)")
                        .id(index)
                    }
                }
                .font(.subheadline)
                .padding(.horizontal, 16)
            }
            .onChange(of: crumbs, initial: true) { _, crumbs in proxy.scrollTo(crumbs.count - 1, anchor: .trailing) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("files.breadcrumbs")
    }
}

extension FolderEntry {
    /// 列表骨架的佔位項目(`redacted` 畫成灰條)。
    static func skeletonPlaceholder(_ index: Int) -> FolderEntry {
        FolderEntry(name: "Folder name placeholder", kind: .folder, size: 1024, modified: nil)
    }
}

/// 資料夾列骨架(#496):檔案頁與新增聊天的資料夾挑選共用,整區一個「載入中」。
struct FolderSkeletonRows: View {
    let count: Int
    let identifier: String
    var label: LocalizedStringKey = "Loading…"

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                FolderEntryRow<FolderRoute>(entry: .skeletonPlaceholder(index), route: nil)
                    .padding(.vertical, 10)
            }
        }
        .skeleton(identifier: identifier, label: label)
    }
}

/// 檔案 tab「上傳檔案」的來源。正式用系統文件挑選器;UI 測試用替身(挑選器在另一個行程,XCUITest 操作不了)。
public enum FileUploadSource: Sendable, Equatable {
    case system
    /// UI 測試:不開挑選器,直接上傳 `simulatedFileName`(Demo 主機的家目錄已有同名項目,所以一定回「已有同名項目」的說明)。
    case simulated

    public static let simulatedFileName = "README.md"
}

extension EnvironmentValues {
    @Entry public var fileUploadSource: FileUploadSource = .system
}
