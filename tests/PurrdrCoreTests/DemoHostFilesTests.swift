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
}
