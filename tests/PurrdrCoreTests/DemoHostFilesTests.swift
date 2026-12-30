import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機的主機檔案管理(#1137):`files.roots`、`files.list`、`files.download` 走 Demo 的主機服務傳輸,
/// 與真主機同一條程式路徑(`HTTPSHostConnection` 的 `HostFileManaging`);UI 測試的檔案 tab 靠它。
@Suite("Demo 主機的主機檔案管理")
struct DemoHostFilesTests {
    static func connection() -> HTTPSHostConnection {
        HTTPSHostConnection(transport: DemoHostServiceTransport(host: DemoHost()), deviceToken: { "demo-device-token" })
    }

    @Test("允許的根目錄只有 Demo 家目錄,附可拷貝的設定指令範例")
    func roots() async throws {
        let roots = try await Self.connection().filesRoots()

        #expect(roots.roots == [HostFilesRoot(path: "/Users/demo", isDefault: true)])
        #expect(roots.addCommandExample.hasPrefix("purrdr file-roots add"))
    }

    @Test("列家目錄:資料夾與檔案、有修改時間;範圍外回 outOfScope,不存在回 notFound")
    func list() async throws {
        let connection = Self.connection()

        let page = try await connection.filesList(path: "/Users/demo", cursor: nil, limit: nil)

        #expect(page.path == "/Users/demo")
        #expect(page.entries.contains { $0.name == "ledger" && $0.isDirectory })
        #expect(page.entries.contains { !$0.isDirectory && $0.size != nil })
        #expect(page.entries.allSatisfy { $0.modifiedAt != nil })
        await #expect(throws: HostFileManagementError.outOfScope) { _ = try await connection.filesList(path: "/Users", cursor: nil, limit: nil) }
        await #expect(throws: HostFileManagementError.notFound) { _ = try await connection.filesList(path: "/Users/demo/nope", cursor: nil, limit: nil) }
    }

    @Test("分頁:limit 比項目數小就給 next_cursor,接著取完")
    func pagination() async throws {
        let connection = Self.connection()
        let all = try await connection.filesList(path: "/Users/demo", cursor: nil, limit: nil).entries.map(\.name)
        try #require(all.count >= 2)

        let first = try await connection.filesList(path: "/Users/demo", cursor: nil, limit: 1)
        let second = try await connection.filesList(path: "/Users/demo", cursor: first.nextCursor, limit: 1)

        #expect(first.entries.count == 1)
        #expect(first.nextCursor != nil)
        #expect(first.entries.map(\.name) + second.entries.map(\.name) == Array(all.prefix(2)))
    }

    @Test("下載家目錄裡的檔案:有內容與版本;資料夾回 notFile,範圍外回 outOfScope")
    func download() async throws {
        let connection = Self.connection()
        let files = try await connection.filesList(path: "/Users/demo", cursor: nil, limit: nil).entries
        let file = try #require(files.first { !$0.isDirectory })

        let chunk = try await connection.filesDownload(path: "/Users/demo/\(file.name)", offset: 0, length: 4096, version: nil)

        #expect(!chunk.bytes.isEmpty)
        #expect(chunk.endOfFile)
        #expect(chunk.size == chunk.bytes.count)
        await #expect(throws: HostFileManagementError.notFile) {
            _ = try await connection.filesDownload(path: "/Users/demo/ledger", offset: 0, length: 10, version: nil)
        }
        await #expect(throws: HostFileManagementError.outOfScope) {
            _ = try await connection.filesDownload(path: "/etc/hosts", offset: 0, length: 10, version: nil)
        }
    }

    @Test("Demo 的寫入類操作:新增資料夾、改名、複製、移動、刪除(含 dry_run 計數與同名拒絕)")
    func mutations() async throws {
        let connection = Self.connection()

        let made = try await connection.filesMkdir(path: "/Users/demo/new")
        #expect(made == "/Users/demo/new")
        await #expect(throws: HostFileManagementError.other(code: "files_already_exists", message: "files_already_exists")) {
            _ = try await connection.filesMkdir(path: "/Users/demo/new")
        }
        let renamed = try await connection.filesRename(path: "/Users/demo/new", newName: "renamed")
        #expect(renamed == "/Users/demo/renamed")

        let copied = try await connection.filesCopy(paths: ["/Users/demo/README.md"], destinationDirectory: "/Users/demo/renamed")
        #expect(copied.first?.ok == true)
        #expect(copied.first?.destinationPath == "/Users/demo/renamed/README.md")
        let moved = try await connection.filesMove(paths: ["/Users/demo/renamed"], destinationDirectory: "/Users/demo/notes")
        #expect(moved.first?.destinationPath == "/Users/demo/notes/renamed")

        let preview = try await connection.filesDelete(paths: ["/Users/demo/notes"], dryRun: true)
        #expect(preview.first?.files == 2)
        #expect(preview.first?.directories == 1)
        let deleted = try await connection.filesDelete(paths: ["/Users/demo/notes", "/Users/demo/nope"], dryRun: false)
        #expect(deleted.map(\.ok) == [true, false])
        #expect(try deleted.element(at: 1).errorCode == .filesNotFound)
        let page = try await connection.filesList(path: "/Users/demo", cursor: nil, limit: nil)
        #expect(!page.entries.contains { $0.name == "notes" })
    }

    @Test("Demo 的文字編輯:讀、帶版本寫入、舊版本回 versionMismatch、新增已存在的檔案被拒")
    func textEditing() async throws {
        let connection = Self.connection()

        let file = try await connection.filesTextRead(path: "/Users/demo/README.md")
        let written = try await connection.filesTextWrite(path: "/Users/demo/README.md", text: "edited\n", expectedVersion: file.version)
        guard case .written(let version, let size) = written else { Issue.record("應該寫入"); return }
        #expect(size == 7)
        let stale = try await connection.filesTextWrite(path: "/Users/demo/README.md", text: "again", expectedVersion: file.version)
        #expect(stale == .versionMismatch(currentVersion: version, size: 7))
        await #expect(throws: HostTextError.alreadyExists) {
            _ = try await connection.filesTextWrite(path: "/Users/demo/README.md", text: "x", expectedVersion: nil)
        }
        let created = try await connection.filesTextWrite(path: "/Users/demo/fresh.txt", text: "hi", expectedVersion: nil)
        guard case .written(_, let createdSize) = created else { Issue.record("應該新增"); return }
        #expect(createdSize == 2)
    }
}

extension DemoHostFilesTests {
    @Test("Demo 演得出磁碟滿了:寫進 full-disk 資料夾的動作都被拒,刪除不受影響")
    func diskFull() async throws {
        let connection = Self.connection()
        let full = "/Users/demo/weather-app/full-disk"

        await #expect(throws: HostFileManagementError.diskFull) { _ = try await connection.filesMkdir(path: "\(full)/new") }
        await #expect(throws: HostFileManagementError.diskFull) {
            _ = try await connection.filesRename(path: "\(full)/draft.md", newName: "other.md")
        }
        let file = try await connection.filesTextRead(path: "\(full)/draft.md")
        await #expect(throws: HostFileManagementError.diskFull) {
            _ = try await connection.filesTextWrite(path: "\(full)/draft.md", text: "edited", expectedVersion: file.version)
        }
        let copied = try await connection.filesCopy(paths: ["/Users/demo/README.md"], destinationDirectory: full)
        #expect(copied.map(\.errorCode) == [.filesDiskFull])
        let moved = try await connection.filesMove(paths: ["/Users/demo/README.md"], destinationDirectory: full)
        #expect(moved.map(\.errorCode) == [.filesDiskFull])
        await #expect(throws: HostFileManagementError.diskFull) {
            _ = try await connection.uploadToFolder(
                FolderUpload(folder: full, name: "a.txt", originalSize: 1, encoding: .identity, transferSize: 1), payload: Data([1]))
        }
        let deleted = try await connection.filesDelete(paths: ["\(full)/draft.md"], dryRun: false)
        #expect(deleted.map(\.ok) == [true])
    }

    @Test("Demo 演得出檔案正在使用:in-use.log 不能刪除、改名、移動、覆寫;同批其他項照做")
    func inUse() async throws {
        let connection = Self.connection()
        let locked = "/Users/demo/weather-app/in-use.log"

        let deleted = try await connection.filesDelete(
            paths: [locked, "/Users/demo/weather-app/forecast.swift"], dryRun: false)
        #expect(deleted.map(\.errorCode) == [.filesInUse, nil])
        await #expect(throws: HostFileManagementError.inUse) { _ = try await connection.filesRename(path: locked, newName: "x.log") }
        let moved = try await connection.filesMove(paths: [locked], destinationDirectory: "/Users/demo/notes")
        #expect(moved.map(\.errorCode) == [.filesInUse])
        let file = try await connection.filesTextRead(path: locked)
        await #expect(throws: HostFileManagementError.inUse) {
            _ = try await connection.filesTextWrite(path: locked, text: "edited", expectedVersion: file.version)
        }
    }
}
