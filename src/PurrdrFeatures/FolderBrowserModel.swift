import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH

/// 檔案瀏覽(行為規格 F13、主機檔案管理 #1137):列出主機的資料夾(從預設根目錄開始,分頁)、打開資料夾、上一層、排序、
/// 搜尋已載入的項目、QuickLook 預覽檔案、查看允許的根目錄、上傳檔案到目前的資料夾。
/// 後面的票(#1138、#1140、#1141)在同一個 model 加動作:列表狀態在 `phase`,動作走各自的方法與 `notice`,不動這裡的載入流程。
///
/// 每檔上限 25 MB:上傳前先看檔案大小，超過就不讀檔、不送指令。
@MainActor
@Observable
public final class FolderBrowserModel {
    public enum Phase: Equatable {
        case loading
        case loaded(FolderListing)
        case failed(DisplayedError)
        /// 路徑不在允許的根目錄內(`files_out_of_scope`):畫面說明並列出允許的根目錄。
        case outOfScope
    }

    /// 排序的欄位。資料夾永遠排在檔案前面,同值時依名稱。
    public enum SortKey: String, CaseIterable, Sendable {
        case name, modified, size
    }

    /// 允許的根目錄(只看,手機不能改)的讀取狀態。
    public enum AllowedFolders: Equatable {
        case loading
        case loaded(HostFilesRoots)
        case failed(DisplayedError)
    }

    /// 預覽下載的進度(bytes)。
    public struct PreviewProgress: Equatable, Sendable {
        public var received: Int
        public var total: Int
    }

    public private(set) var phase: Phase = .loading
    /// 目前的資料夾(主機上的絕對路徑);還沒列出家目錄時是 `nil`。
    public private(set) var path: String?
    /// 上傳中的檔名。
    public private(set) var uploading: String?
    /// 一次性的提示(上傳失敗、檔案太大)。
    public var notice: DisplayedError?
    /// 上傳時主機已有同名項目、自動改名後的檔名(永不覆寫);畫面顯示一則說明,可關閉。
    public var renamedUpload: String?
    public let hostName: String
    /// 頂列搜尋欄的字串(#500):只比對目前資料夾**已載入**的項目名稱(沒有主機端搜尋);換資料夾就清掉。
    public var query = ""
    public var sortKey: SortKey = .name
    public var sortAscending = true
    /// 正在載入下一頁。
    public private(set) var isLoadingMore = false
    /// 這個資料夾允許的根目錄清單(`loadAllowedFolders()` 讀);還沒讀是 `nil`。
    public private(set) var allowedFolders: AllowedFolders?
    /// 正在下載準備預覽的檔名;沒有是 `nil`。
    public private(set) var previewing: String?
    public private(set) var previewProgress: PreviewProgress?
    /// 預覽下載好的檔案(畫面綁 `quickLookPreview`;系統關掉預覽時設回 `nil`)。
    public var previewFile: URL?

    /// 家目錄(第一次列出的資料夾):麵包屑以「~」代表。
    private var home: String?

    /// 文字檔編輯(#1140):主機服務有檔案管理時由 `HostMember` 接上;`nil` 是不提供編輯。
    package var textEditing: TextEditingCoordinator?

    /// 清單經主機服務(`directory.list`,#783)。
    private let listing: any HostFolderListing
    /// 主機檔案管理(`files.roots`;沒有主機服務時是 `nil`,不顯示允許的根目錄)。
    private let files: (any HostFileManaging)?
    /// QuickLook 預覽用的下載(`files.download`);沒有時檔案列不能預覽。
    private let downloader: HostFileManagementDownloader?
    private var previewTask: Task<Void, Never>?
    /// 寫入類動作(#1141):刪除、重新命名、新增資料夾、移動、複製與多選批次;沒有主機服務連線時是 `nil`。
    private let fileOperationsBackend: (any HostFileOperating)?
    private let isReadOnlyDevice: @MainActor () -> Bool
    public private(set) var fileOperations: FileOperationsModel?
    /// 上傳與下載的設定(#1138):連線方式決定直連或中繼的大小規則、可放大上限的下載器。
    private let transferSetup: FileTransferSetup
    @ObservationIgnored private var cachedTransfer: FileTransferModel?
    /// 上傳到目前的資料夾(主機服務的 `folder.upload.*`,#783)。
    private let folders: HostFolders
    /// 每次載入加一;晚到的舊結果丟棄。
    private var generation = 0

    public init(
        listing: any HostFolderListing, folders: HostFolders, hostName: String,
        files: (any HostFileManaging)? = nil, downloader: HostFileManagementDownloader? = nil,
        operations: (any HostFileOperating)? = nil, isReadOnly: @escaping @MainActor () -> Bool = { false },
        transferSetup: FileTransferSetup = FileTransferSetup()
    ) {
        self.transferSetup = transferSetup
        self.listing = listing
        self.files = files
        self.downloader = downloader
        fileOperationsBackend = operations
        isReadOnlyDevice = isReadOnly
        self.folders = folders
        self.hostName = hostName
        fileOperations = makeFileOperations()
    }

    /// 從指定資料夾開始的一層(push 進來的下一層,#620):沿用主機與家目錄,路徑一開始就有,麵包屑不必等載入。
    private init(child path: String, of parent: FolderBrowserModel) {
        listing = parent.listing
        files = parent.files
        downloader = parent.downloader
        fileOperationsBackend = parent.fileOperationsBackend
        isReadOnlyDevice = parent.isReadOnlyDevice
        transferSetup = parent.transferSetup
        folders = parent.folders
        hostName = parent.hostName
        home = parent.home
        textEditing = parent.textEditing
        self.path = path
        fileOperations = makeFileOperations()
    }

    /// 這一層的寫入動作 model(每一層各自的選取狀態;目前資料夾與已載入的項目都讀這個 model)。
    private func makeFileOperations() -> FileOperationsModel? {
        guard let backend = fileOperationsBackend else { return nil }
        return FileOperationsModel(
            operations: backend, browser: files, isReadOnly: isReadOnlyDevice,
            currentPath: { [weak self] in self?.path },
            loadedEntries: { [weak self] in
                guard let self, case .loaded(let listing) = phase else { return [] }
                return listing.entries
            },
            reload: { [weak self] in await self?.load() })
    }

    /// 點資料夾推入的下一層。
    package func child(at path: String) -> FolderBrowserModel { FolderBrowserModel(child: path, of: self) }

    /// 這一列的完整路徑(給文字檔編輯用);還沒列出時是 `nil`。
    package func filePath(for entry: FolderEntry) -> String? { navigation.child(entry.name) }

    /// 可以看允許的根目錄(主機服務有檔案管理)。
    public var offersAllowedFolders: Bool { files != nil }

    /// 點這個項目要推入的資料夾路徑;檔案與還沒列出時是 `nil`。
    package func childPath(for entry: FolderEntry) -> String? {
        guard entry.kind == .folder || entry.kind == .symlink else { return nil }
        return navigation.child(entry.name)
    }

    public var isSearching: Bool { !trimmedQuery.isEmpty }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 目前資料夾要顯示的項目:沒搜尋是已載入的全部,有搜尋是名稱含搜尋字串的(不分大小寫);依 `sortKey` 排序(資料夾在前)。
    public var visibleEntries: [FolderEntry] {
        guard case .loaded(let listing) = phase else { return [] }
        let matching = isSearching ? listing.entries.filter { $0.name.localizedCaseInsensitiveContains(trimmedQuery) } : listing.entries
        return sorted(matching)
    }

    /// 還有下一頁沒載入。
    public var hasMore: Bool {
        guard case .loaded(let listing) = phase else { return false }
        return listing.nextCursor != nil
    }

    /// 正在搜尋、而且還有沒載入的項目:搜尋只看已載入的,畫面提示並給「載入更多」。
    public var searchIsPartial: Bool { isSearching && hasMore }

    /// 同一個欄位再點一次反向,換欄位從由小到大開始。
    public func sort(by key: SortKey) {
        if sortKey == key {
            sortAscending.toggle()
        } else {
            sortKey = key
            sortAscending = true
        }
    }

    private func sorted(_ entries: [FolderEntry]) -> [FolderEntry] {
        let ascending = sortAscending
        switch sortKey {
        case .name:
            return entries.sorted { a, b in
                if (a.kind == .folder) != (b.kind == .folder) { return a.kind == .folder }
                return ascending ? FolderListing.order(a, b) : FolderListing.order(b, a)
            }
        case .size:
            return entries.sorted { a, b in
                if (a.kind == .folder) != (b.kind == .folder) { return a.kind == .folder }
                if a.size != b.size { return ascending ? a.size < b.size : a.size > b.size }
                return FolderListing.order(a, b)
            }
        case .modified:
            let dated = entries.map { (entry: $0, date: Self.date(of: $0.modified)) }
            return dated.sorted { a, b in
                if (a.entry.kind == .folder) != (b.entry.kind == .folder) { return a.entry.kind == .folder }
                if a.date != b.date { return ascending ? a.date < b.date : a.date > b.date }
                return FolderListing.order(a.entry, b.entry)
            }.map(\.entry)
        }
    }

    /// 沒有修改時間的排最舊。
    private static func date(of components: DateComponents?) -> Date {
        components.flatMap { Calendar.current.date(from: $0) } ?? .distantPast
    }

    /// 資料夾最後一段;根目錄是「/」(Windows 是「C:\」)。路徑依主機的語法切段(#26)。
    public var title: String {
        guard let path else { return String(localized: "Files") }
        return HostPathSyntax.isRoot(path) ? path : (HostPathSyntax.lastComponent(path).map(String.init) ?? path)
    }

    public var canGoUp: Bool { navigation.canGoUp }

    /// 路徑麵包屑(#273,原型 purrdr-screens 定案版:「~ › Projects › ledger」):由上而下每一層一段，最後一段是目前的資料夾。
    /// 家目錄與它底下以「~」開頭;家目錄外從根目錄(`/`、`C:\`)開始。路徑依主機的語法切段(#26)。
    public var breadcrumbs: [FolderBreadcrumb] { FolderBreadcrumb.trail(to: path, home: home) }

    /// 點麵包屑的一段：打開那一層。
    public func go(to crumb: FolderBreadcrumb) async {
        guard crumb.path != path else { return }
        await list(crumb.path)
    }

    private var navigation: FolderNavigation { FolderNavigation(current: path) }

    /// 重新載入目前的資料夾(一開始是家目錄)。
    public func load() async {
        await list(path)
    }

    private func list(_ target: String?) async {
        generation += 1
        let generation = generation
        // 重新整理已經列出的同一個資料夾:留著原本的列,不退回載入中(#496)。
        let isRefresh: Bool
        if case .loaded = phase, target == path { isRefresh = true } else { isRefresh = false }
        if !isRefresh { phase = .loading; query = "" }
        do {
            let listing = try await self.listing.list(target)
            guard self.generation == generation else { return }
            if target == nil, home == nil { home = listing.path }
            path = listing.path
            phase = .loaded(listing)
        } catch {
            guard self.generation == generation else { return }
            if let target { path = target }
            if case HostFileManagementError.outOfScope = error {
                phase = .outOfScope
            } else {
                phase = .failed(DisplayedError(Self.message(for: error), error: error))
            }
        }
    }

    // MARK: - 分頁

    /// 載入下一頁並接在已載入的項目後面(同名的略過);失敗時留著游標、提示可以再試。
    public func loadMore() async {
        guard case .loaded(let current) = phase, let cursor = current.nextCursor, let path, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let generation = generation
        do {
            let next = try await listing.list(path, cursor: cursor)
            guard self.generation == generation, case .loaded(let latest) = phase else { return }
            var seen = Set(latest.entries.map(\.name))
            let added = next.entries.filter { seen.insert($0.name).inserted }
            phase = .loaded(FolderListing(path: latest.path, entries: latest.entries + added, nextCursor: next.nextCursor))
        } catch {
            guard self.generation == generation else { return }
            notice = DisplayedError(Self.message(for: error), error: error)
        }
    }

    // MARK: - 允許的根目錄

    /// 讀這台主機允許的根目錄與設定指令範例(沒有主機服務時什麼都不做)。
    public func loadAllowedFolders() async {
        guard let files else { return }
        allowedFolders = .loading
        do {
            allowedFolders = .loaded(try await files.filesRoots())
        } catch {
            if error is CancellationError { allowedFolders = nil; return }
            allowedFolders = .failed(DisplayedError(Self.message(for: error), error: error))
        }
    }

    // MARK: - 預覽

    /// 這一列點了可以預覽:一般檔案、而且有下載能力。
    public func canPreview(_ entry: FolderEntry) -> Bool { entry.kind == .file && downloader != nil }

    /// 點檔案:下載到快取後交給 QuickLook(`previewFile`)。同時只預覽一個;資料夾、symlink 與沒有下載能力時不動作。
    public func startPreview(_ entry: FolderEntry) {
        guard entry.kind == .file, downloader != nil, previewTask == nil else { return }
        previewTask = Task {
            await preview(entry)
            previewTask = nil
        }
    }

    /// 取消預覽下載(不再送下一塊)。
    public func cancelPreview() { previewTask?.cancel() }

    private func preview(_ entry: FolderEntry) async {
        guard let downloader, let target = navigation.child(entry.name) else { return }
        previewing = entry.name
        previewProgress = nil
        defer {
            previewing = nil
            previewProgress = nil
        }
        do {
            let file = try await downloader.download(target) { [weak self] received, total in
                Task { @MainActor in self?.previewProgress = PreviewProgress(received: received, total: total) }
            }
            previewFile = file
        } catch is CancellationError {
            // 使用者取消:不提示。
        } catch {
            notice = DisplayedError(Self.message(for: error), error: error)
        }
    }

    // MARK: - 上傳

    /// 上傳與下載(#1138):進度、取消、中繼額度確認與分享都在這個 model,檔案頁的提示與清單重新整理經這個 model 回來。
    public var transfer: FileTransferModel {
        if let cachedTransfer { return cachedTransfer }
        let model = FileTransferModel(
            folders: folders, downloader: transferSetup.downloader, route: transferSetup.route,
            hostMaximum: { [weak self] in
                guard case .loaded(let roots)? = self?.allowedFolders else { return nil }
                return roots.limits.fileMaximumBytes
            },
            reportError: { [weak self] in self?.notice = $0 },
            reportRenamed: { [weak self] in self?.renamedUpload = $0 },
            didUpload: { [weak self] in await self?.load() },
            addFolderCommand: { [weak self] in
                guard let self else { return nil }
                if self.allowedFolders == nil { await self.loadAllowedFolders() }
                guard case .loaded(let roots)? = self.allowedFolders else { return nil }
                return roots.addCommandExample
            })
        cachedTransfer = model
        return model
    }

    /// 上傳文件挑選器選到的檔案到目前的資料夾(大小規則與進度見 `FileTransferModel`)。
    public func upload(fileAt url: URL) async {
        guard let path else { return }
        transfer.startUpload(fileAt: url, to: path)
    }

    /// 這一列可以下載分享:一般檔案、而且有下載能力。
    public func canDownload(_ entry: FolderEntry) -> Bool { entry.kind == .file && transfer.canDownload }

    /// 下載到快取並分享(`transfer.shareFile`)。
    public func startDownload(_ entry: FolderEntry) {
        guard canDownload(entry), let target = navigation.child(entry.name) else { return }
        transfer.startDownload(path: target, name: entry.name, size: Int(entry.size))
    }

    /// 上傳到目前的資料夾，成功後重新整理清單。主機上已有同名項目時拒絕(永不覆寫)。
    public func upload(_ data: Data, named name: String) async {
        guard let path, uploading == nil else { return }
        uploading = name
        defer { uploading = nil }
        renamedUpload = nil
        do {
            let outcome = try await folders.upload(data, named: name, to: path)
            if outcome.renamed { renamedUpload = outcome.path.split(separator: "/").last.map(String.init) ?? outcome.path }
        } catch {
            notice = DisplayedError(Self.message(for: error), error: error)
            return
        }
        await list(path)
    }

    static func message(for error: any Error) -> String {
        switch error {
        case HostFileManagementError.notFound:
            String(localized: "This folder isn’t on the host anymore.")
        case HostFileManagementError.notDirectory:
            String(localized: "This isn’t a folder.")
        case HostFileManagementError.notFile:
            String(localized: "This isn’t a file.")
        case HostFileManagementError.permissionDenied:
            String(localized: "The host doesn’t let Purrdr open this.")
        case HostFileManagementError.tooLarge:
            String(localized: "This file is too large to preview.")
        case HostFileManagementError.versionMismatch:
            String(localized: "The file changed while it was loading. Try again.")
        case HostFileManagementError.outOfScope:
            String(localized: "This folder isn’t one Purrdr can manage.")
        case HostFileManagementError.diskFull:
            String(localized: "This host is out of disk space, so this wasn’t done. Free up some space on the host first.")
        case HostFileManagementError.inUse:
            String(localized: "Another app on the host is using this, so this wasn’t done. Close that app, then try again.")
        // 主機回了認得、但沒有專屬說明的結果(含舊版主機的 `internal_error`):連得上,只是沒做完,不猜原因。
        case HostFileManagementError.other:
            String(localized: "The host couldn’t finish this.")
        case HostFolderError.cannotOpen(let detail):
            detail.isEmpty
                ? String(localized: "Couldn’t open this folder.")
                : String(localized: "Couldn’t open this folder. \(detail)")
        case HostFolderError.tooLarge:
            String(localized: "Files over 25 MB can’t be uploaded.")
        case HostFolderError.invalidName:
            String(localized: "This file name can’t be used on the host.")
        case HostFolderError.notAllowed:
            String(localized: "Purrdr can’t save files in this folder.")
        case HostFolderError.interrupted, HostFolderError.deadlineExceeded:
            String(localized: "The upload was interrupted. Nothing was saved on the host.")
        case HostFolderError.unexpectedPath:
            String(localized: "The host saved the file somewhere unexpected.")
        case HostFolderError.failed(let detail):
            detail.isEmpty
                ? String(localized: "The host couldn’t save the file.")
                : String(localized: "The host couldn’t save the file. \(detail)")
        default:
            HostErrorText.message(for: error)
        }
    }
}

/// 檔案頁路徑麵包屑的一段：顯示的名稱與那一層的路徑。
public struct FolderBreadcrumb: Equatable, Hashable, Sendable {
    public var title: String
    public var path: String
    /// 家目錄(顯示「~」,VoiceOver 念「家目錄」)。
    public var isHome: Bool

    public init(title: String, path: String, isHome: Bool = false) {
        self.title = title
        self.path = path
        self.isHome = isHome
    }

    /// 從根目錄(或家目錄)到 `path` 的每一層;家目錄與它底下以「~」開頭。檔案頁與資料夾瀏覽共用。
    static func trail(to path: String?, home: String?) -> [FolderBreadcrumb] {
        guard let path else { return [] }
        var chain = [path]
        while let parent = HostPathSyntax.parent(of: chain[0]) { chain.insert(parent, at: 0) }
        if let home, let start = chain.firstIndex(of: home) {
            return [FolderBreadcrumb(title: "~", path: home, isHome: true)] + chain[(start + 1)...].map(crumb)
        }
        return chain.map(crumb)
    }

    private static func crumb(_ path: String) -> FolderBreadcrumb {
        let title = HostPathSyntax.isRoot(path) ? path : (HostPathSyntax.lastComponent(path).map(String.init) ?? path)
        return FolderBreadcrumb(title: title, path: path)
    }
}
