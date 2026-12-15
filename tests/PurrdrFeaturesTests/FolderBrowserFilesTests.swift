import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 檔案瀏覽走主機檔案管理(#1137、spec #1131 故事 5~7、20、21、22、30):分頁、排序、搜尋只看已載入、範圍外、允許的根目錄、QuickLook 預覽。
@MainActor
@Suite("檔案瀏覽:主機檔案管理")
struct FolderBrowserFilesTests {
    static let home = "/Users/demo"

    static func entry(_ name: String, folder: Bool = false, size: Int? = nil, modified: Int? = nil) -> HostFilesEntry {
        HostFilesEntry(name: name, isDirectory: folder, size: folder ? nil : (size ?? 1), modifiedAt: modified)
    }

    static func files(pageSize: Int = 200, _ entries: [HostFilesEntry]? = nil, contents: [String: Data] = [:]) -> FakeHostFileManagement {
        FakeHostFileManagement(
            folders: [
                home: entries ?? [entry("ledger", folder: true), entry("notes.txt", size: 12), entry("README.md", size: 300)],
                "\(home)/ledger": [entry("export.csv", size: 2048)],
            ],
            contents: contents, pageSize: pageSize)
    }

    static func model(_ files: FakeHostFileManagement, cacheDirectory: URL? = nil) -> FolderBrowserModel {
        let directory = cacheDirectory ?? FileManager.default.temporaryDirectory.appending(path: "purrdr-browse-\(UUID().uuidString)")
        return FolderBrowserModel(
            listing: HostFilesFolderListing(files: files), folders: HostFolders(transport: FolderBrowserModelTests.Uploader()),
            hostName: "Studio Mac", files: files, downloader: HostFileManagementDownloader(files: files, directory: directory))
    }

    static func names(_ model: FolderBrowserModel) -> [String] { model.visibleEntries.map(\.name) }

    // MARK: - 起點與分頁

    @Test("第一次列出從預設根目錄開始(files.roots → files.list),麵包屑以「~」代表它")
    func startsAtDefaultRoot() async {
        let files = Self.files()
        let model = Self.model(files)

        await model.load()

        #expect(model.path == Self.home)
        #expect(files.listCalls.map(\.path) == [Self.home])
        #expect(model.breadcrumbs.map(\.title) == ["~"])
        #expect(Self.names(model) == ["ledger", "notes.txt", "README.md"])
    }

    @Test("分頁:有 next_cursor 就還有下一頁,載入更多接在後面;最後一頁沒有游標;同名不重複")
    func pagination() async {
        let all = (1...5).map { Self.entry("file\($0).txt") }
        let files = Self.files(pageSize: 2, all)
        let model = Self.model(files)

        await model.load()
        #expect(Self.names(model) == ["file1.txt", "file2.txt"])
        #expect(model.hasMore)

        await model.loadMore()
        #expect(Self.names(model) == ["file1.txt", "file2.txt", "file3.txt", "file4.txt"])
        #expect(model.hasMore)
        await model.loadMore()
        #expect(Self.names(model).count == 5)
        #expect(!model.hasMore)
        #expect(files.listCalls.map(\.cursor) == [nil, "2", "4"])

        await model.loadMore()
        #expect(files.listCalls.count == 3, "沒有下一頁就不再送請求")
    }

    @Test("載入更多失敗:留著已載入的項目與游標、給提示,可以再試")
    func loadMoreFailureKeepsState() async {
        let failing = FailingListing(first: FolderListing(path: Self.home, entries: [FolderEntry(name: "a.txt", kind: .file, size: 1)], nextCursor: "1"))
        let model = FolderBrowserModel(
            listing: failing, folders: HostFolders(transport: FolderBrowserModelTests.Uploader()), hostName: "Studio Mac")
        await model.load()

        await model.loadMore()

        #expect(model.notice != nil)
        #expect(model.hasMore)
        #expect(Self.names(model) == ["a.txt"])

        failing.failure = nil
        failing.second = FolderListing(path: Self.home, entries: [FolderEntry(name: "b.txt", kind: .file, size: 1)])
        await model.loadMore()
        #expect(Self.names(model) == ["a.txt", "b.txt"])
        #expect(!model.hasMore)
    }

    /// 第一頁正常、第二頁依設定失敗或回下一頁。
    final class FailingListing: HostFolderListing, @unchecked Sendable {
        let first: FolderListing
        var second: FolderListing?
        var failure: (any Error)? = HostFolderError.cannotOpen("")

        init(first: FolderListing) { self.first = first }

        func list(_ path: String?) async throws -> FolderListing { first }

        func list(_ path: String?, cursor: String?) async throws -> FolderListing {
            guard cursor != nil else { return first }
            if let failure { throw failure }
            return second ?? first
        }
    }

    // MARK: - 搜尋(只看已載入)

    @Test("搜尋只比對已載入的項目;還有下一頁時標示不完整,載入後才找得到")
    func searchOnlyCoversLoadedItems() async {
        let files = Self.files(pageSize: 2, [Self.entry("alpha.txt"), Self.entry("beta.txt"), Self.entry("gamma.txt")])
        let model = Self.model(files)
        await model.load()

        model.query = "gamma"
        #expect(model.visibleEntries.isEmpty)
        #expect(model.searchIsPartial)

        await model.loadMore()
        #expect(Self.names(model) == ["gamma.txt"])
        #expect(!model.searchIsPartial)
    }

    // MARK: - 排序

    @Test("預設依名稱(不分大小寫),資料夾在前;同一欄位再選一次反向,資料夾仍在前")
    func sortByName() async {
        let files = Self.files([Self.entry("b.txt"), Self.entry("A.txt"), Self.entry("zeta", folder: true), Self.entry("alpha", folder: true)])
        let model = Self.model(files)
        await model.load()

        #expect(Self.names(model) == ["alpha", "zeta", "A.txt", "b.txt"])
        model.sort(by: .name)
        #expect(!model.sortAscending)
        #expect(Self.names(model) == ["zeta", "alpha", "b.txt", "A.txt"])
    }

    @Test("依大小與修改時間排序:資料夾在前,同值依名稱;換欄位從由小到大開始")
    func sortBySizeAndDate() async {
        let files = Self.files([
            Self.entry("big.bin", size: 9000, modified: 1_700_000_300_000), Self.entry("small.bin", size: 10, modified: 1_700_000_100_000),
            Self.entry("mid.bin", size: 500, modified: 1_700_000_200_000), Self.entry("dir", folder: true, modified: 1_700_000_900_000),
            Self.entry("unknown.bin", size: 500),
        ])
        let model = Self.model(files)
        await model.load()

        model.sort(by: .size)
        #expect(model.sortAscending)
        #expect(Self.names(model) == ["dir", "small.bin", "mid.bin", "unknown.bin", "big.bin"])
        model.sort(by: .size)
        #expect(Self.names(model) == ["dir", "big.bin", "mid.bin", "unknown.bin", "small.bin"])

        model.sort(by: .modified)
        #expect(model.sortAscending)
        #expect(Self.names(model) == ["dir", "unknown.bin", "small.bin", "mid.bin", "big.bin"], "沒有修改時間的排最舊")
        model.sort(by: .modified)
        #expect(Self.names(model) == ["dir", "big.bin", "mid.bin", "small.bin", "unknown.bin"])
    }

    // MARK: - 範圍外與允許的根目錄

    @Test("路徑在允許範圍外(files_out_of_scope):畫面狀態是 outOfScope,不是一般錯誤")
    func outOfScope() async {
        let model = Self.model(Self.files()).child(at: "/etc")

        await model.load()

        #expect(model.phase == .outOfScope)
    }

    @Test("資料夾不存在:一般錯誤說明(不洩漏是排除還是不存在)")
    func notFound() async {
        let model = Self.model(Self.files()).child(at: "\(Self.home)/gone")

        await model.load()

        guard case .failed(let failure) = model.phase else { Issue.record("應該是 failed"); return }
        #expect(failure.text == "This folder isn’t on the host anymore.")
    }

    @Test("沒有任何允許的根目錄:預設起點列不出來,是 outOfScope")
    func noRoots() async {
        let files = FakeHostFileManagement(roots: [])
        let model = Self.model(files)

        await model.load()

        #expect(model.phase == .outOfScope)
        #expect(model.path == nil)
    }

    @Test("允許的根目錄:讀出清單與可拷貝的設定指令範例;讀不到顯示失敗、可再試")
    func allowedFolders() async {
        let files = Self.files()
        let model = Self.model(files)
        #expect(model.offersAllowedFolders)
        #expect(model.allowedFolders == nil)

        await model.loadAllowedFolders()
        guard case .loaded(let roots) = model.allowedFolders else { Issue.record("應該讀到根目錄"); return }
        #expect(roots.roots == [HostFilesRoot(path: Self.home, isDefault: true)])
        #expect(roots.addCommandExample == "purrdr file-roots add /path/to/folder")

        files.failRoots(with: HostServiceError.connectionLost)
        await model.loadAllowedFolders()
        guard case .failed = model.allowedFolders else { Issue.record("應該是 failed"); return }
    }

    @Test("沒有主機服務連線的組合:不顯示允許的根目錄、檔案不能預覽")
    func withoutFileManagement() {
        let model = FolderBrowserModel(
            listing: FailingListing(first: FolderListing(path: Self.home, entries: [])),
            folders: HostFolders(transport: FolderBrowserModelTests.Uploader()), hostName: "Studio Mac")

        #expect(!model.offersAllowedFolders)
        #expect(!model.canPreview(FolderEntry(name: "a.txt", kind: .file, size: 1)))
    }

    // MARK: - 預覽

    @Test("點檔案:分塊下載到快取,完成後 previewFile 是本機檔案(內容一致);資料夾不能預覽")
    func previewDownloadsFile() async throws {
        let body = Data((0..<1000).map { UInt8($0 % 251) })
        let files = Self.files(contents: ["\(Self.home)/notes.txt": body])
        let directory = FileManager.default.temporaryDirectory.appending(path: "purrdr-browse-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = Self.model(files, cacheDirectory: directory)
        await model.load()
        let folder = FolderEntry(name: "ledger", kind: .folder, size: 0)
        #expect(!model.canPreview(folder))

        model.startPreview(FolderEntry(name: "notes.txt", kind: .file, size: 1000))
        try await waitUntil { await model.previewFile != nil }

        let url = try #require(model.previewFile)
        #expect(url.lastPathComponent == "notes.txt")
        #expect(try Data(contentsOf: url) == body)
        #expect(model.previewing == nil)
        #expect(model.notice == nil)
    }

    @Test("預覽失敗(例如超過大小):提示說明、不開預覽")
    func previewFailureShowsNotice() async throws {
        let files = Self.files(contents: ["\(Self.home)/notes.txt": Data("x".utf8)])
        files.queueDownloadFailures([HostFileManagementError.tooLarge])
        let model = Self.model(files)
        await model.load()

        model.startPreview(FolderEntry(name: "notes.txt", kind: .file, size: 1))
        try await waitUntil { await model.notice != nil }

        #expect(model.notice?.text == "This file is too large to preview.")
        #expect(model.previewFile == nil)
    }
}
