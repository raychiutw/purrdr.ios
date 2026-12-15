import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 主機檔案管理的下載到快取(#1137):分塊、版本、快取、上限、失敗不留殘檔。
@Suite("主機檔案管理:下載到快取")
struct HostFileManagementDownloaderTests {
    static let path = "/Users/demo/report.pdf"

    static func directory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "purrdr-filesdl-\(UUID().uuidString)")
    }

    static func files(_ body: Data) -> FakeHostFileManagement {
        FakeHostFileManagement(folders: ["/Users/demo": []], contents: [path: body])
    }

    static func leftovers(in directory: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).map(\.lastPathComponent).filter { $0.hasPrefix(".partial-") }
    }

    @Test("多塊下載:內容完整、檔名保留(QuickLook 看副檔名)、進度從 0 到總量")
    func downloadsInChunks() async throws {
        let body = Data((0..<2500).map { UInt8($0 % 241) })
        let files = Self.files(body)
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = HostFileManagementDownloader(files: files, directory: directory, chunkBytes: 1000)
        let progress = ProgressLog()

        let url = try await downloader.download(Self.path) { received, total in progress.add(received, total) }

        #expect(try Data(contentsOf: url) == body)
        #expect(url.lastPathComponent == "report.pdf")
        #expect(progress.values.first == [0, 2500])
        #expect(progress.values.last == [2500, 2500])
        // 第一塊不帶版本,之後每塊帶第一塊回報的版本。
        let calls = files.downloadCalls
        #expect(calls.map(\.offset) == [0, 1000, 2000])
        #expect(calls.first?.version == nil)
        #expect(calls.dropFirst().allSatisfy { $0.version == "v1" })
        #expect(Self.leftovers(in: directory).isEmpty)
    }

    @Test("同一個版本已下載過:直接用快取檔,不再下載後面的塊;新版本換掉舊版本")
    func cacheByVersion() async throws {
        let files = Self.files(Data(repeating: 1, count: 3000))
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = HostFileManagementDownloader(files: files, directory: directory, chunkBytes: 1000)

        let first = try await downloader.download(Self.path)
        let callsAfterFirst = files.downloadCalls.count
        let second = try await downloader.download(Self.path)

        #expect(second == first)
        #expect(files.downloadCalls.count == callsAfterFirst + 1, "只多問第一塊(查版本)")

        files.setVersion("v2")
        files.setContents(Data(repeating: 2, count: 10), at: Self.path)
        let updated = try await downloader.download(Self.path)

        #expect(updated != first)
        #expect(try Data(contentsOf: updated) == Data(repeating: 2, count: 10))
        #expect(!FileManager.default.fileExists(atPath: first.path), "舊版本刪掉")
    }

    @Test("下載到一半檔案被改(版本不符):重新下載一次;一再被改就丟 versionMismatch")
    func versionMismatchRetries() async throws {
        let body = Data(repeating: 7, count: 2000)
        let files = Self.files(body)
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = HostFileManagementDownloader(files: files, directory: directory, chunkBytes: 1000)

        // 第一塊就丟 versionMismatch(替身依序失敗):下載器重來一次後成功。
        files.queueDownloadFailures([HostFileManagementError.versionMismatch])
        let url = try await downloader.download(Self.path)
        #expect(try Data(contentsOf: url) == body)

        files.queueDownloadFailures([HostFileManagementError.versionMismatch, HostFileManagementError.versionMismatch])
        await #expect(throws: HostFileManagementError.versionMismatch) { _ = try await downloader.download("/Users/demo/other.bin") }
        #expect(Self.leftovers(in: directory).isEmpty)
    }

    @Test("超過預覽上限:不下載後面的塊、丟 tooLarge、不留檔")
    func tooLarge() async throws {
        let files = Self.files(Data(repeating: 0, count: 5000))
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = HostFileManagementDownloader(files: files, directory: directory, chunkBytes: 1000, maximumBytes: 4000)

        await #expect(throws: HostFileManagementError.tooLarge) { _ = try await downloader.download(Self.path) }

        #expect(files.downloadCalls.count == 1)
        #expect(!FileManager.default.fileExists(atPath: directory.path) || Self.leftovers(in: directory).isEmpty)
    }

    @Test("空檔案:下載成功、內容是空的")
    func emptyFile() async throws {
        let files = Self.files(Data())
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = HostFileManagementDownloader(files: files, directory: directory)

        let url = try await downloader.download(Self.path)

        #expect(try Data(contentsOf: url).isEmpty)
    }

    @Test("主機拒絕(範圍外、不存在):原樣丟出,不留殘檔")
    func hostErrors() async {
        let files = Self.files(Data("x".utf8))
        let directory = Self.directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let downloader = HostFileManagementDownloader(files: files, directory: directory)

        await #expect(throws: HostFileManagementError.outOfScope) { _ = try await downloader.download("/etc/passwd") }
        await #expect(throws: HostFileManagementError.notFound) { _ = try await downloader.download("/Users/demo/missing.txt") }
    }

    /// 記下進度回報。
    final class ProgressLog: @unchecked Sendable {
        private let lock = NSLock()
        private var _values: [[Int]] = []
        var values: [[Int]] { lock.withLock { _values } }
        func add(_ received: Int, _ total: Int) { lock.withLock { _values.append([received, total]) } }
    }
}
