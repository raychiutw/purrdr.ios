import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 檔案瀏覽的 model:清單經主機服務(`HostFolderListing`,#783),上傳經主機服務(`FolderUploading`,見 `HTTPSFolderUploadTests`),這裡用記錄送出內容的替身。
@MainActor
@Suite("檔案瀏覽")
struct FolderBrowserModelTests {
    /// 記憶體裡的資料夾樹:依路徑回清單(`nil` = 家目錄 `/Users/demo`);沒有的路徑丟 `cannotOpen`。
    final class Tree: HostFolderListing, @unchecked Sendable {
        var listings: [String: FolderListing]
        var home = "/Users/demo"
        var gate: AsyncStream<Void>?
        private(set) var requested: [String?] = []

        init(_ listings: [FolderListing]) {
            self.listings = Dictionary(uniqueKeysWithValues: listings.map { ($0.path, $0) })
        }

        func list(_ path: String?) async throws -> FolderListing {
            requested.append(path)
            if let gate { for await _ in gate { break } }
            guard let listing = listings[path ?? home] else { throw HostFolderError.cannotOpen("") }
            return listing
        }
    }

    static let home = FolderListing(path: "/Users/demo", entries: [
        FolderEntry(name: "ledger", kind: .folder, size: 0), FolderEntry(name: ".zshrc", kind: .file, size: 12),
    ])
    static let ledger = FolderListing(path: "/Users/demo/ledger", entries: [FolderEntry(name: "export.csv", kind: .file, size: 2048)])

    static func tree() -> Tree {
        Tree([home, ledger, FolderListing(path: "/Users", entries: []), FolderListing(path: "/", entries: [FolderEntry(name: "tmp", kind: .folder, size: 0)]),
              FolderListing(path: "/tmp", entries: [])])
    }

    /// 記下收到的上傳,回傳設定好的結果(預設:放在請求的資料夾、不改名)。
    final class Uploader: FolderUploading, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [(upload: FolderUpload, payload: Data)] = []
        var outcome: FolderUploadOutcome?
        var failure: (any Error)?
        var uploads: [(upload: FolderUpload, payload: Data)] { lock.withLock { sent } }

        func uploadToFolder(_ upload: FolderUpload, payload: Data) async throws -> FolderUploadOutcome {
            lock.withLock { sent.append((upload, payload)) }
            if let failure { throw failure }
            return outcome ?? FolderUploadOutcome(path: "\(upload.folder)/\(upload.name)", renamed: false)
        }
    }

    static func model(_ tree: Tree, uploader: Uploader = Uploader()) -> FolderBrowserModel {
        FolderBrowserModel(listing: tree, folders: HostFolders(transport: uploader), hostName: "Studio Mac")
    }

    static func listed(_ model: FolderBrowserModel) -> [String] {
        if case .loaded(let listing) = model.phase { return listing.entries.map(\.name) }
        return []
    }

    @Test("搜尋只比對目前資料夾的項目名稱(不分大小寫、前後空白不算);清掉搜尋回到全部(#500)")
    func searchFiltersCurrentFolder() async throws {
        let model = Self.model(Self.tree())
        await model.load()
        #expect(model.visibleEntries.map(\.name) == ["ledger", ".zshrc"])
        model.query = "  LED "
        #expect(model.visibleEntries.map(\.name) == ["ledger"])
        model.query = "zzz"
        #expect(model.visibleEntries.isEmpty)
        #expect(model.isSearching)
        model.query = ""
        #expect(model.visibleEntries.count == 2)
        #expect(!model.isSearching)
    }

    @Test("路徑麵包屑(#273,原型):家目錄底下以「~」開頭，每段可點回那一層;家目錄外從根目錄開始")
    func breadcrumbs() async throws {
        let model = Self.model(Self.tree())

        await model.load()
        #expect(model.breadcrumbs.map(\.title) == ["~"])
        let ledgerPath = try #require(model.childPath(for: FolderEntry(name: "ledger", kind: .folder, size: 96)))
        let child = model.child(at: ledgerPath)
        await child.load()
        #expect(child.breadcrumbs.map(\.title) == ["~", "ledger"])
        #expect(child.breadcrumbs.map(\.path) == ["/Users/demo", "/Users/demo/ledger"])

        await child.go(to: try #require(child.breadcrumbs.first))
        #expect(child.path == "/Users/demo")
        await child.go(to: FolderBreadcrumb(title: "Users", path: "/Users"))
        #expect(child.breadcrumbs.map(\.title) == ["/", "Users"])
        #expect(child.breadcrumbs.map(\.path) == ["/", "/Users"])
    }

    @Test("資料夾是 push(#620):子層的 model 從那個資料夾開始、沿用家目錄,麵包屑立刻有完整路徑;route 來自項目名稱")
    func childLevelStartsAtFolder() async throws {
        let root = Self.model(Self.tree())
        await root.load()
        #expect(root.childPath(for: FolderEntry(name: "export.csv", kind: .file, size: 1)) == nil, "檔案不能打開")
        let path = try #require(root.childPath(for: FolderEntry(name: "ledger", kind: .folder, size: 96)))
        #expect(path == "/Users/demo/ledger")

        let child = root.child(at: path)
        #expect(child.breadcrumbs.map(\.title) == ["~", "ledger"], "還沒載入也看得到路徑")
        #expect(child.title == "ledger")
        await child.load()
        #expect(Self.listed(child) == ["export.csv"])
        #expect(root.path == "/Users/demo", "子層不改動上一層")
    }

    @Test("骨架(#496):第一次列資料夾時是載入中,骨架列數取上次列過的項目數;列完記住新的數量")
    func skeletonRowCountFollowsLastListing() async throws {
        let store = InMemorySkeletonRowCountStore()
        store.save(5, for: .files)
        let model = FolderBrowserModel(listing: Self.tree(), folders: HostFolders(transport: Uploader()), hostName: "Studio Mac", skeletonRowCounts: store)
        #expect(model.phase == .loading)
        #expect(model.loadingRowCount == 5)

        await model.load()
        #expect(Self.listed(model).count == 2)
        #expect(model.loadingRowCount == SkeletonLoading.rowCountRange.lowerBound)
        #expect(store.load(.files) == 2)
    }

    @Test("骨架(#496):下拉重新整理已經列出的資料夾,讀取中仍顯示原本的列,不退回骨架")
    func refreshKeepsContent() async throws {
        let tree = Self.tree()
        let model = Self.model(tree)
        await model.load()
        let before = Self.listed(model)

        // 第二次讀取卡住:重新整理期間仍顯示原本的列。
        let (gate, release) = AsyncStream<Void>.makeStream()
        tree.gate = gate
        let refreshing = Task { await model.load() }
        defer { refreshing.cancel(); release.finish() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.phase != .loading)
        #expect(Self.listed(model) == before)
    }

    @Test("先列家目錄：標題是資料夾最後一段，副標是主機")
    func listsHome() async throws {
        let tree = Self.tree()
        let model = Self.model(tree)

        await model.load()

        #expect(tree.requested == [nil])
        #expect(Self.listed(model) == ["ledger", ".zshrc"])
        #expect(model.path == "/Users/demo")
        #expect(model.title == "demo")
        #expect(model.hostName == "Studio Mac")
        #expect(model.canGoUp)
    }

    @Test("主機服務太舊：顯示請更新主機服務,不當成空資料夾")
    func showsUpdateRequiredForOldHostService() async throws {
        struct Old: HostFolderListing {
            func list(_ path: String?) async throws -> FolderListing {
                throw HostServiceError.hostServiceUpdateRequired(.directoryListFiles, installedVersion: "0.20.0")
            }
        }
        let model = FolderBrowserModel(listing: Old(), folders: HostFolders(transport: Uploader()), hostName: "Studio Mac")

        await model.load()

        guard case .failed(let failure) = model.phase else { Issue.record("應該是失敗"); return }
        #expect(failure.text == HostErrorText.hostServiceMessage(.hostServiceUpdateRequired(.directoryListFiles, installedVersion: "0.20.0")))
    }

    @Test("打不開的資料夾：顯示打不開")
    func showsCannotOpen() async throws {
        let model = Self.model(Self.tree())
        await model.load()

        let missing = model.child(at: "/Users/demo/nope")
        await missing.load()

        guard case .failed(let failure) = missing.phase else { Issue.record("應該是失敗"); return }
        #expect(failure.text == "Couldn’t open this folder.")
    }

    @Test("打開資料夾、回上一層")
    func opensFolderAndGoesUp() async throws {
        let model = Self.model(Self.tree())
        await model.load()

        let child = model.child(at: try #require(model.childPath(for: FolderEntry(name: "ledger", kind: .folder, size: 96))))
        await child.load()
        #expect(child.title == "ledger")
        #expect(Self.listed(child) == ["export.csv"])

        await child.go(to: FolderBreadcrumb(title: "~", path: "/Users/demo"))
        #expect(child.path == "/Users/demo")
    }

    @Test("根目錄沒有上一層;根目錄底下的資料夾路徑不重複斜線")
    func rootHasNoParent() async throws {
        let tree = Self.tree()
        tree.home = "/"
        let model = Self.model(tree)
        await model.load()

        #expect(model.title == "/")
        #expect(!model.canGoUp)
        let child = model.child(at: try #require(model.childPath(for: FolderEntry(name: "tmp", kind: .folder, size: 64))))
        await child.load()
        #expect(child.path == "/tmp")
    }

    @Test("檔案不能打開(不再讀清單)")
    func filesDoNotOpen() async throws {
        let tree = Self.tree()
        let model = Self.model(tree)
        await model.load()

        #expect(model.childPath(for: FolderEntry(name: ".zshrc", kind: .file, size: 12)) == nil)

        #expect(tree.requested.count == 1)
        #expect(model.path == "/Users/demo")
    }

    @Test("上傳到目前的資料夾，成功後重新整理清單")
    func uploadsAndReloads() async throws {
        let uploader = Uploader()
        let tree = Self.tree()
        let model = Self.model(tree, uploader: uploader)
        await model.load()

        await model.upload(Data("hello".utf8), named: "notes.txt")

        let sent = try #require(uploader.uploads.first)
        #expect(sent.upload.folder == "/Users/demo" && sent.upload.name == "notes.txt" && sent.payload == Data("hello".utf8))
        #expect(model.notice == nil)
        #expect(model.renamedUpload == nil)
        #expect(model.uploading == nil)
        #expect(tree.requested == [nil, "/Users/demo"], "上傳完成後重新列出目前的資料夾")
    }

    @Test("超過 25 MB 的檔案拒絕上傳：不讀檔、不送出，說明上限")
    func rejectsLargeFileBeforeReading() async throws {
        let uploader = Uploader()
        let model = Self.model(Self.tree(), uploader: uploader)
        await model.load()
        let file = FileManager.default.temporaryDirectory.appending(path: "purrdr-big-\(UUID().uuidString).bin")
        #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(HostFolders.maximumUploadSize + 1))
        try handle.close()

        await model.upload(fileAt: file)

        #expect(model.notice?.text == "Files over 25 MB can’t be uploaded.")
        #expect(uploader.uploads.isEmpty)
    }

    @Test("同名檔案已存在：主機自動改名(永不覆寫),畫面記下改過的檔名並仍重新整理清單")
    func explainsRenamedUpload() async throws {
        let uploader = Uploader()
        uploader.outcome = FolderUploadOutcome(path: "/Users/demo/.zshrc (1)", renamed: true)
        let tree = Self.tree()
        let model = Self.model(tree, uploader: uploader)
        await model.load()

        await model.upload(Data("x".utf8), named: ".zshrc")

        #expect(model.renamedUpload == ".zshrc (1)")
        #expect(model.notice == nil)
        #expect(tree.requested == [nil, "/Users/demo"])
    }

    @Test("下一次上傳會清掉上一次的「已改名」說明")
    func renamedNoticeResetsOnNextUpload() async throws {
        let uploader = Uploader()
        uploader.outcome = FolderUploadOutcome(path: "/Users/demo/a (1).txt", renamed: true)
        let model = Self.model(Self.tree(), uploader: uploader)
        await model.load()
        await model.upload(Data("x".utf8), named: "a.txt")
        #expect(model.renamedUpload == "a (1).txt")

        uploader.outcome = FolderUploadOutcome(path: "/Users/demo/b.txt", renamed: false)
        await model.upload(Data("x".utf8), named: "b.txt")

        #expect(model.renamedUpload == nil)
    }

    @Test("主機拒絕這個資料夾(directory_not_allowed):說明存不進去,不重新整理", arguments: [
        (HostFolderError.notAllowed, "Purrdr can’t save files in this folder."),
        (HostFolderError.interrupted, "The upload was interrupted. Nothing was saved on the host."),
    ])
    func explainsUploadFailure(error: HostFolderError, text: String) async throws {
        let uploader = Uploader()
        uploader.failure = error
        let tree = Self.tree()
        let model = Self.model(tree, uploader: uploader)
        await model.load()

        await model.upload(Data("x".utf8), named: "a.txt")

        #expect(model.notice?.text == text)
        #expect(tree.requested == [nil])
    }
}
