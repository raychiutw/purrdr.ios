import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 檔案頁的資料夾清單經主機服務(#783、raychiutw/purrdr.host#171):`directory.list` 帶 `include_files`,不再跑 `ls` 腳本。
@Suite("檔案頁清單經主機服務", .timeLimit(.minutes(1)))
struct HostServiceFolderListingTests {
    final class Browser: DirectoryBrowsing, @unchecked Sendable {
        var home: String? = "/Users/demo"
        var results: [String: Result<HostServiceProtocol.DirectoryListResult, any Error>] = [:]
        private(set) var requests: [(path: String, includeFiles: Bool)] = []

        func hostServiceVersion() async throws -> String? { "0.21.0" }
        func homeDirectory() async throws -> String? { home }
        func listDirectory(path: String) async throws -> HostServiceProtocol.DirectoryListResult {
            try await listDirectory(path: path, includeFiles: false)
        }
        func listDirectory(path: String, includeFiles: Bool) async throws -> HostServiceProtocol.DirectoryListResult {
            requests.append((path, includeFiles))
            guard let result = results[path] else { throw DirectoryListError.notFound }
            return try result.get()
        }
    }

    static let utc = TimeZone(identifier: "UTC")!

    static func result(_ path: String, _ entries: [HostServiceProtocol.DirectoryEntry]) -> HostServiceProtocol.DirectoryListResult {
        .init(requestId: "r", path: path, directories: entries.filter(\.isDirectory).map(\.name), truncated: false, entries: entries)
    }

    @Test("沒指定路徑:列家目錄;帶 include_files,資料夾排在檔案前、大小與修改時間轉成清單項目")
    func listsHomeWithFiles() async throws {
        let browser = Browser()
        browser.results["/Users/demo"] = .success(Self.result("/Users/demo", [
            .init(name: "notes.md", isDirectory: false, size: 2048, modifiedAt: 1_767_225_601_234),
            .init(name: "ledger", isDirectory: true, modifiedAt: 1_767_139_200_000),
            .init(name: "current", isDirectory: true, isSymlink: true),
        ]))
        let lister = HostServiceFolderListing(browser: browser, timeZone: Self.utc)

        let listing = try await lister.list(nil)

        #expect(browser.requests.map(\.path) == ["/Users/demo"])
        #expect(browser.requests.map(\.includeFiles) == [true])
        #expect(listing.path == "/Users/demo")
        #expect(listing.entries.map(\.name) == ["current", "ledger", "notes.md"])
        #expect(listing.entries.map(\.kind) == [.folder, .folder, .file])
        let notes = try #require(listing.entries.last)
        #expect(notes.size == 2048)
        #expect(notes.modified == DateComponents(year: 2026, month: 1, day: 1, hour: 0, minute: 0))
        #expect(listing.entries[0].modified == nil, "主機沒給修改時間")
    }

    @Test("指定路徑原樣送出;找不到、不允許、讀不了都是「打不開這個資料夾」")
    func mapsFailures() async throws {
        let browser = Browser()
        browser.results["/Users/demo/x"] = .failure(DirectoryListError.notAllowed)
        let lister = HostServiceFolderListing(browser: browser, timeZone: Self.utc)

        await #expect(throws: HostFolderError.cannotOpen("")) { try await lister.list("/Users/demo/x") }
        await #expect(throws: HostFolderError.cannotOpen("")) { try await lister.list("/nope") }
        #expect(browser.requests.map(\.path) == ["/Users/demo/x", "/nope"])
    }

    @Test("主機服務太舊(沒有 entries)的錯誤原樣丟出,畫面才能說「請更新主機服務」")
    func oldHostServiceErrorPropagates() async throws {
        let browser = Browser()
        browser.results["/Users/demo"] = .failure(HostServiceError.hostServiceUpdateRequired(.directoryListFiles, installedVersion: "0.20.0"))
        let lister = HostServiceFolderListing(browser: browser, timeZone: Self.utc)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.directoryListFiles, installedVersion: "0.20.0")) {
            try await lister.list(nil)
        }
    }

    @Test("不知道家目錄時不列(不猜路徑)")
    func noHomeDirectory() async throws {
        let browser = Browser()
        browser.home = nil
        let lister = HostServiceFolderListing(browser: browser, timeZone: Self.utc)

        await #expect(throws: HostFolderError.cannotOpen("")) { try await lister.list(nil) }
        #expect(browser.requests.isEmpty)
    }
}
