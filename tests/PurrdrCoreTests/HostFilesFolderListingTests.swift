import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 檔案頁的清單經 `files.list`(#1137):預設根目錄起點、項目對應、分頁游標、範圍外。
@Suite("主機檔案管理:資料夾清單")
struct HostFilesFolderListingTests {
    static let utc = TimeZone(identifier: "UTC")!

    @Test("沒指定路徑:從預設根目錄開始(不是第一個、而是標為預設的那個)")
    func startsAtDefaultRoot() async throws {
        let files = FakeHostFileManagement(
            roots: [HostFilesRoot(path: "/srv/data", isDefault: false), HostFilesRoot(path: "/Users/demo", isDefault: true)],
            folders: ["/Users/demo": [HostFilesEntry(name: "a.txt", isDirectory: false, size: 3)], "/srv/data": []])

        let listing = try await HostFilesFolderListing(files: files, timeZone: Self.utc).list(nil)

        #expect(listing.path == "/Users/demo")
        #expect(files.listCalls.map(\.path) == ["/Users/demo"])
    }

    @Test("項目對應:資料夾大小 0、檔案大小、修改時間(毫秒轉年月日時分);保留主機給的順序與游標")
    func mapsEntries() async throws {
        let files = FakeHostFileManagement(
            folders: ["/Users/demo": [
                HostFilesEntry(name: "z.txt", isDirectory: false, size: 12, modifiedAt: 1_794_822_060_000),
                HostFilesEntry(name: "docs", isDirectory: true, modifiedAt: nil),
                HostFilesEntry(name: "later.txt", isDirectory: false),
            ]],
            pageSize: 2)

        let listing = try await HostFilesFolderListing(files: files, timeZone: Self.utc).list("/Users/demo")

        #expect(listing.entries.map(\.name) == ["z.txt", "docs"], "順序原樣,排序在畫面 model")
        #expect(try listing.entries.element(at: 0).kind == .file)
        #expect(try listing.entries.element(at: 0).size == 12)
        #expect(try listing.entries.element(at: 0).modified == DateComponents(year: 2026, month: 11, day: 16, hour: 9, minute: 41))
        #expect(try listing.entries.element(at: 1).kind == .folder)
        #expect(try listing.entries.element(at: 1).size == 0)
        #expect(try listing.entries.element(at: 1).modified == nil)
        #expect(listing.nextCursor == "2")

        let next = try await HostFilesFolderListing(files: files, timeZone: Self.utc).list("/Users/demo", cursor: "2")
        #expect(next.entries.map(\.name) == ["later.txt"])
        #expect(try next.entries.element(at: 0).size == 0, "沒給大小當 0")
        #expect(next.nextCursor == nil)
    }

    @Test("範圍外與沒有根目錄都是 outOfScope")
    func outOfScope() async {
        let files = FakeHostFileManagement(folders: ["/Users/demo": []])
        await #expect(throws: HostFileManagementError.outOfScope) { _ = try await HostFilesFolderListing(files: files).list("/etc") }

        let none = FakeHostFileManagement(roots: [])
        await #expect(throws: HostFileManagementError.outOfScope) { _ = try await HostFilesFolderListing(files: none).list(nil) }
    }
}
