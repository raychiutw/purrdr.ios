import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 檔案頁的上傳與下載(#1138):直連與中繼的上限與提示、進度、取消不留殘檔、同名改名、分享。
@MainActor
@Suite("主機檔案管理:上傳與下載")
struct FileTransferModelTests {
    static let mebibyte = 1_048_576

    /// 指定大小的暫存檔(稀疏,不佔實際空間)。
    static func sparseFile(bytes: Int) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "purrdr-transfer-\(UUID().uuidString).bin")
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(bytes))
        try handle.close()
        return file
    }

    static func uploadModel(route: HostFileTransferPolicy.Route, uploader: FolderBrowserModelTests.Uploader) -> FolderBrowserModel {
        FolderBrowserModel(
            listing: FolderBrowserModelTests.tree(),
            folders: HostFolders(transport: uploader, maximumSize: HostFileTransferPolicy.absoluteMaximum), hostName: "Studio Mac",
            transferSetup: FileTransferSetup(route: route))
    }

    // MARK: - 上傳

    @Test("直連:100 MiB 的檔案直接傳,不問;傳完重新整理清單")
    func directUploadWithoutPrompt() async throws {
        let uploader = FolderBrowserModelTests.Uploader()
        let model = Self.uploadModel(route: .direct, uploader: uploader)
        await model.load()
        let file = try Self.sparseFile(bytes: 100 * Self.mebibyte)
        defer { try? FileManager.default.removeItem(at: file) }

        await model.upload(fileAt: file)
        #expect(model.transfer.confirmation == nil)
        await model.transfer.finished()

        let sent = try #require(uploader.uploads.first)
        #expect(sent.upload.folder == "/Users/demo" && sent.upload.originalSize == 100 * Self.mebibyte)
        #expect(model.notice == nil)
        #expect(model.transfer.active == nil)
    }

    @Test("同名自動改名:畫面記下改過的檔名")
    func reportsRename() async throws {
        let uploader = FolderBrowserModelTests.Uploader()
        uploader.outcome = FolderUploadOutcome(path: "/Users/demo/data (1).bin", renamed: true)
        let model = Self.uploadModel(route: .direct, uploader: uploader)
        await model.load()
        let file = try Self.sparseFile(bytes: 1024)
        defer { try? FileManager.default.removeItem(at: file) }

        await model.upload(fileAt: file)
        await model.transfer.finished()

        #expect(model.renamedUpload == "data (1).bin")
    }

    @Test("中繼:10 MiB 以內直接傳,不問")
    func relaySmallUploadWithoutPrompt() async throws {
        let uploader = FolderBrowserModelTests.Uploader()
        let model = Self.uploadModel(route: .relay, uploader: uploader)
        await model.load()
        let file = try Self.sparseFile(bytes: 10 * Self.mebibyte)
        defer { try? FileManager.default.removeItem(at: file) }

        await model.upload(fileAt: file)
        await model.transfer.finished()

        #expect(model.transfer.confirmation == nil)
        #expect(uploader.uploads.count == 1)
    }

    @Test("中繼:超過 10 MiB 先提示,同意後才傳")
    func relayLargeUploadAsksFirst() async throws {
        let uploader = FolderBrowserModelTests.Uploader()
        let model = Self.uploadModel(route: .relay, uploader: uploader)
        await model.load()
        let file = try Self.sparseFile(bytes: 20 * Self.mebibyte)
        defer { try? FileManager.default.removeItem(at: file) }

        await model.upload(fileAt: file)

        #expect(model.transfer.confirmation?.direction == .upload)
        #expect(model.transfer.confirmation?.size == 20 * Self.mebibyte)
        #expect(uploader.uploads.isEmpty, "同意之前什麼都不送")

        model.transfer.confirmRelayQuota()
        await model.transfer.finished()

        #expect(model.transfer.confirmation == nil)
        #expect(uploader.uploads.count == 1)
    }

    @Test("中繼:提示後不同意,什麼都不傳")
    func relayDeclined() async throws {
        let uploader = FolderBrowserModelTests.Uploader()
        let model = Self.uploadModel(route: .relay, uploader: uploader)
        await model.load()
        let file = try Self.sparseFile(bytes: 20 * Self.mebibyte)
        defer { try? FileManager.default.removeItem(at: file) }

        await model.upload(fileAt: file)
        model.transfer.declineRelayQuota()
        await model.transfer.finished()

        #expect(model.transfer.confirmation == nil)
        #expect(model.transfer.active == nil)
        #expect(uploader.uploads.isEmpty)
        #expect(model.notice == nil)
    }

    @Test("中繼:超過 50 MiB 不給傳,建議改用直連")
    func relayTooLargeUpload() async throws {
        let uploader = FolderBrowserModelTests.Uploader()
        let model = Self.uploadModel(route: .relay, uploader: uploader)
        await model.load()
        let file = try Self.sparseFile(bytes: 50 * Self.mebibyte + 1)
        defer { try? FileManager.default.removeItem(at: file) }

        await model.upload(fileAt: file)

        #expect(model.transfer.confirmation == nil)
        #expect(model.notice?.text == "Files over 50 MiB can’t go through the relay. Connect to this host directly to transfer larger files.")
        #expect(uploader.uploads.isEmpty)
    }

    @Test("主機拒絕(upload_too_large):說明檔案太大")
    func hostRefusesLargeUpload() async throws {
        let uploader = FolderBrowserModelTests.Uploader()
        uploader.failure = HostFolderError.tooLarge
        let model = Self.uploadModel(route: .direct, uploader: uploader)
        await model.load()
        let file = try Self.sparseFile(bytes: 1024)
        defer { try? FileManager.default.removeItem(at: file) }

        await model.upload(fileAt: file)
        await model.transfer.finished()

        #expect(model.notice?.text == "This file is too large to send.")
    }

    // MARK: - 下載與分享

    static let home = "/Users/demo"

    static func downloadModel(
        files: any HostFileManaging, directory: URL, route: HostFileTransferPolicy.Route, chunkBytes: Int = 1000
    ) -> FolderBrowserModel {
        FolderBrowserModel(
            listing: HostFilesFolderListing(files: files), folders: HostFolders(transport: FolderBrowserModelTests.Uploader()),
            hostName: "Studio Mac", files: files,
            transferSetup: FileTransferSetup(
                downloader: HostFilesDownloader(
                    files: files, directory: directory, chunkBytes: chunkBytes, maximumBytes: HostFileTransferPolicy.absoluteMaximum),
                route: route))
    }

    static func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "purrdr-transfer-cache-\(UUID().uuidString)")
    }

    static func leftovers(in directory: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).map(\.lastPathComponent).filter { $0.hasPrefix(".partial-") }
    }

    @Test("下載:寫進快取、內容完整,完成後交給分享")
    func downloadsAndOffersShare() async throws {
        let body = Data((0..<2500).map { UInt8($0 % 241) })
        let files = FakeHostFileManagement(
            folders: [Self.home: [HostFilesEntry(name: "report.pdf", isDirectory: false, size: body.count)]],
            contents: ["\(Self.home)/report.pdf": body])
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = Self.downloadModel(files: files, directory: directory, route: .direct)
        await model.load()
        let entry = try #require(model.visibleEntries.first)
        #expect(model.canDownload(entry))

        model.startDownload(entry)
        await model.transfer.finished()

        let shared = try #require(model.transfer.shareFile)
        #expect(shared.lastPathComponent == "report.pdf")
        #expect(try Data(contentsOf: shared) == body)
        #expect(model.transfer.active == nil)
        #expect(model.notice == nil)
    }

    @Test("資料夾不能下載")
    func foldersCannotBeDownloaded() async throws {
        let files = FakeHostFileManagement(folders: [Self.home: [HostFilesEntry(name: "docs", isDirectory: true)], "\(Self.home)/docs": []])
        let model = Self.downloadModel(files: files, directory: Self.directory(), route: .direct)
        await model.load()
        let entry = try #require(model.visibleEntries.first)

        #expect(!model.canDownload(entry))
        model.startDownload(entry)
        #expect(model.transfer.active == nil)
        #expect(files.downloadCalls.isEmpty)
    }

    @Test("直連:超過 200 MiB 的檔案不下載,說明上限")
    func directDownloadTooLarge() async throws {
        let files = FakeHostFileManagement(
            folders: [Self.home: [HostFilesEntry(name: "big.iso", isDirectory: false, size: 300 * Self.mebibyte)]],
            contents: ["\(Self.home)/big.iso": Data("x".utf8)])
        let model = Self.downloadModel(files: files, directory: Self.directory(), route: .direct)
        await model.load()

        model.startDownload(try #require(model.visibleEntries.first))

        #expect(model.notice?.text == "Purrdr can’t transfer files over 200 MiB.")
        #expect(files.downloadCalls.isEmpty)
    }

    @Test("中繼:超過 10 MiB 先提示,同意後才下載;不同意就不下載")
    func relayDownloadAsksFirst() async throws {
        let files = FakeHostFileManagement(
            folders: [Self.home: [HostFilesEntry(name: "video.mov", isDirectory: false, size: 20 * Self.mebibyte)]],
            contents: ["\(Self.home)/video.mov": Data("clip".utf8)])
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = Self.downloadModel(files: files, directory: directory, route: .relay)
        await model.load()
        let entry = try #require(model.visibleEntries.first)

        model.startDownload(entry)
        #expect(model.transfer.confirmation?.direction == .download)
        #expect(files.downloadCalls.isEmpty)

        model.transfer.declineRelayQuota()
        #expect(model.transfer.confirmation == nil && files.downloadCalls.isEmpty)

        model.startDownload(entry)
        model.transfer.confirmRelayQuota()
        await model.transfer.finished()
        #expect(model.transfer.shareFile != nil)
    }

    @Test("中繼:超過 50 MiB 不給下載")
    func relayDownloadTooLarge() async throws {
        let files = FakeHostFileManagement(
            folders: [Self.home: [HostFilesEntry(name: "big.zip", isDirectory: false, size: 60 * Self.mebibyte)]],
            contents: ["\(Self.home)/big.zip": Data("x".utf8)])
        let model = Self.downloadModel(files: files, directory: Self.directory(), route: .relay)
        await model.load()

        model.startDownload(try #require(model.visibleEntries.first))

        #expect(model.transfer.confirmation == nil)
        #expect(model.notice?.text.hasPrefix("Files over 50 MiB") == true)
        #expect(files.downloadCalls.isEmpty)
    }

    /// 第二塊之後停住,等取消(模擬慢的下載)。
    final class GatedFiles: HostFileManaging, @unchecked Sendable {
        let base: FakeHostFileManagement
        private let lock = NSLock()
        private var count = 0
        private let gate = AsyncStream<Void>.makeStream()

        init(_ base: FakeHostFileManagement) { self.base = base }

        var downloads: Int { lock.withLock { count } }

        func filesRoots() async throws -> HostFilesRoots { try await base.filesRoots() }

        func filesList(path: String, cursor: String?, limit: Int?) async throws -> HostFilesPage {
            try await base.filesList(path: path, cursor: cursor, limit: limit)
        }

        func filesDownload(path: String, offset: Int, length: Int, version: String?) async throws -> HostFilesDownloadChunk {
            let chunk = try await base.filesDownload(path: path, offset: offset, length: length, version: version)
            let number = lock.withLock {
                count += 1
                return count
            }
            if number >= 2 {
                for await _ in gate.stream { break }
                try Task.checkCancellation()
            }
            return chunk
        }
    }

    @Test("下載中取消:不分享、不提示、不留殘檔")
    func cancelLeavesNothing() async throws {
        let body = Data(repeating: 9, count: 3000)
        let base = FakeHostFileManagement(
            folders: [Self.home: [HostFilesEntry(name: "log.bin", isDirectory: false, size: body.count)]],
            contents: ["\(Self.home)/log.bin": body])
        let files = GatedFiles(base)
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = Self.downloadModel(files: files, directory: directory, route: .direct)
        await model.load()

        model.startDownload(try #require(model.visibleEntries.first))
        #expect(model.transfer.active?.direction == .download)
        for _ in 0..<200 where files.downloads < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(files.downloads >= 2, "第一塊已收到、第二塊停住")

        model.transfer.cancel()
        await model.transfer.finished()

        #expect(model.transfer.active == nil)
        #expect(model.transfer.shareFile == nil)
        #expect(model.notice == nil)
        #expect(Self.leftovers(in: directory).isEmpty)
    }
}
