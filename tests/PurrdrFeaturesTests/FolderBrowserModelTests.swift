import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 檔案瀏覽的 model:清單經主機服務(`HostFolderListing`,#783),上傳經主機通道的腳本(假主機回應上傳指令)。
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

    static func model(_ tree: Tree, host: FakeHost = FakeHost()) -> FolderBrowserModel {
        FolderBrowserModel(listing: tree, folders: HostFolders(channel: host), hostName: "Studio Mac")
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
        let model = FolderBrowserModel(listing: Self.tree(), folders: HostFolders(channel: FakeHost()), hostName: "Studio Mac", skeletonRowCounts: store)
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
        let model = FolderBrowserModel(listing: Old(), folders: HostFolders(channel: FakeHost()), hostName: "Studio Mac")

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
        let host = FakeHost()
        await host.expect(
            HostFolderCommand.upload(folder: "/Users/demo", name: "notes.txt", size: 5),
            reply: FakeReply(stdout: Data("/Users/demo/notes.txt\n".utf8)))
        let tree = Self.tree()
        let model = Self.model(tree, host: host)
        await model.load()

        await model.upload(Data("hello".utf8), named: "notes.txt")

        #expect(await host.executions[0].stdin == Data("hello".utf8))
        #expect(await host.executions[0].closedStdin)
        #expect(await host.unmetExpectations.isEmpty)
        #expect(model.notice == nil)
        #expect(model.uploading == nil)
        #expect(tree.requested == [nil, "/Users/demo"], "上傳完成後重新列出目前的資料夾")
    }

    @Test("超過 25 MB 的檔案拒絕上傳：不讀檔、不送指令，說明上限")
    func rejectsLargeFileBeforeReading() async throws {
        let host = FakeHost()
        let model = Self.model(Self.tree(), host: host)
        await model.load()
        let file = FileManager.default.temporaryDirectory.appending(path: "purrdr-big-\(UUID().uuidString).bin")
        #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(HostFolders.maximumUploadSize + 1))
        try handle.close()

        await model.upload(fileAt: file)

        #expect(model.notice?.text == "Files over 25 MB can’t be uploaded.")
        #expect(await host.executions.isEmpty)
    }

    @Test("同名檔案已存在：說明不會覆寫")
    func explainsExistingName() async throws {
        let host = FakeHost()
        await host.expect(HostFolderCommand.upload(folder: "/Users/demo", name: ".zshrc", size: 1), reply: FakeReply(exitCode: 73))
        let model = Self.model(Self.tree(), host: host)
        await model.load()

        await model.upload(Data("x".utf8), named: ".zshrc")

        #expect(model.notice?.text == "There’s already an item named “.zshrc” in this folder. Rename the file and try again.")
    }
}
