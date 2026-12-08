import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機檔案管理的唯讀操作(#1137、purrdr.host#304):`files.roots`、`files.list`、`files.download` 經主機服務連線。
/// 協定型別還沒 vendor 同步,這裡驗證暫用的原始 JSON 路徑:送出的欄位、回應的解讀、`files_*` 錯誤碼對應。
@Suite("HTTPS 主機檔案管理")
struct HTTPSHostFileManagementTests {
    private static func start(_ replies: [String: [String]]) async throws -> FakeHostService {
        try await FakeHostService.start(.init(fileReplies: replies))
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    @Test("files.roots:根目錄、設定指令範例與上限")
    func roots() async throws {
        let service = try await Self.start([
            "files.roots": [
                #"""
                {"type":"files.roots.result","roots":[{"path":"/Users/demo","is_default":true},{"path":"/srv/data","is_default":false}],
                 "add_command_example":"purrdr file-roots add /path/to/folder",
                 "limits":{"list_page_size":200,"download_chunk_bytes":196608,"text_maximum_bytes":1048576,"file_maximum_bytes":2147483648}}
                """#,
            ],
        ])
        defer { Task { await service.stop() } }

        let roots = try await Self.connection(service).filesRoots()

        #expect(roots.roots == [HostFilesRoot(path: "/Users/demo", isDefault: true), HostFilesRoot(path: "/srv/data", isDefault: false)])
        #expect(roots.addCommandExample == "purrdr file-roots add /path/to/folder")
        #expect(roots.limits == HostFilesLimits(listPageSize: 200, downloadChunkBytes: 196_608, textMaximumBytes: 1_048_576, fileMaximumBytes: 2_147_483_648))
        #expect(service.messages(ofType: "files.roots").count == 1)
    }

    @Test("files.list:送出路徑、游標與筆數;回項目與下一頁游標")
    func list() async throws {
        let service = try await Self.start([
            "files.list": [
                #"""
                {"type":"files.list.result","path":"/Users/demo","next_cursor":"c2",
                 "entries":[{"name":"ledger","is_directory":true,"modified_at":1794822060000},
                            {"name":"notes.txt","is_directory":false,"size":12,"modified_at":1794822060000,"is_symlink":true}]}
                """#,
            ],
        ])
        defer { Task { await service.stop() } }

        let page = try await Self.connection(service).filesList(path: "/Users/demo", cursor: "c1", limit: 50)

        #expect(page.path == "/Users/demo")
        #expect(page.nextCursor == "c2")
        #expect(page.entries == [
            HostFilesEntry(name: "ledger", isDirectory: true, modifiedAt: 1_794_822_060_000),
            HostFilesEntry(name: "notes.txt", isDirectory: false, size: 12, modifiedAt: 1_794_822_060_000, isSymlink: true),
        ])
        let sent = try #require(service.messages(ofType: "files.list").first)
        #expect(sent["path"] as? String == "/Users/demo")
        #expect(sent["cursor"] as? String == "c1")
        #expect(sent["limit"] as? Int == 50)
    }

    @Test("files.list:第一頁不帶游標與筆數;沒有 next_cursor 就是最後一頁")
    func firstPageOmitsCursor() async throws {
        let service = try await Self.start([
            "files.list": [#"{"type":"files.list.result","path":"/Users/demo","entries":[]}"#],
        ])
        defer { Task { await service.stop() } }

        let page = try await Self.connection(service).filesList(path: "/Users/demo", cursor: nil, limit: nil)

        #expect(page.nextCursor == nil)
        let sent = try #require(service.messages(ofType: "files.list").first)
        #expect(sent["cursor"] == nil)
        #expect(sent["limit"] == nil)
    }

    @Test("files.download:第一塊不帶版本,之後帶版本;內容是 base64")
    func download() async throws {
        let service = try await Self.start([
            "files.download": [
                #"{"type":"files.download.result","path":"/Users/demo/a.txt","offset":0,"bytes":"aGVsbG8=","size":5,"version":"v1","end_of_file":true}"#,
            ],
        ])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        let first = try await connection.filesDownload(path: "/Users/demo/a.txt", offset: 0, length: 1024, version: nil)
        _ = try await connection.filesDownload(path: "/Users/demo/a.txt", offset: 0, length: 1024, version: "v1")

        #expect(first.bytes == Data("hello".utf8))
        #expect(first.size == 5)
        #expect(first.version == "v1")
        #expect(first.endOfFile)
        let sent = service.messages(ofType: "files.download")
        #expect(sent.count == 2)
        #expect(sent[0]["version"] == nil)
        #expect(sent[0]["offset"] as? Int == 0)
        #expect(sent[0]["length"] as? Int == 1024)
        #expect(sent[1]["version"] as? String == "v1")
    }

    @Test("files_* 錯誤碼對應到 HostFilesError;不認得的 files_* 保留原碼")
    func errorCodes() async throws {
        let codes: [(String, HostFilesError)] = [
            ("files_out_of_scope", .outOfScope), ("files_not_found", .notFound), ("files_not_directory", .notDirectory),
            ("files_not_file", .notFile), ("files_version_mismatch", .versionMismatch), ("files_too_large", .tooLarge),
            ("files_permission_denied", .permissionDenied), ("files_unsupported", .unsupported),
            ("files_future_code", .other(code: "files_future_code", message: "boom")),
        ]
        for (code, expected) in codes {
            let service = try await Self.start(["files.list": [#"{"type":"error","code":"\#(code)","message":"boom"}"#]])
            defer { Task { await service.stop() } }
            await #expect(throws: expected) {
                _ = try await Self.connection(service).filesList(path: "/x", cursor: nil, limit: nil)
            }
        }
    }

    @Test("更舊的主機服務回 invalid_message:說明需要更新(不當成路徑錯誤);唯讀裝置沿用既有錯誤")
    func nonFilesErrors() async throws {
        let old = try await Self.start(["files.roots": [#"{"type":"error","code":"invalid_message","message":"unknown message type"}"#]])
        defer { Task { await old.stop() } }
        await #expect(throws: HostServiceError.unsupported("files")) { _ = try await Self.connection(old).filesRoots() }

        let readOnly = try await Self.start(["files.roots": [#"{"type":"error","code":"read_only_device","message":"read only"}"#]])
        defer { Task { await readOnly.stop() } }
        await #expect(throws: HostServiceError.readOnlyDevice) { _ = try await Self.connection(readOnly).filesRoots() }
    }

    @Test("錯誤回應不結束連線:同一條連線接著還能再問")
    func errorKeepsConnection() async throws {
        let service = try await Self.start([
            "files.list": [
                #"{"type":"error","code":"files_not_found","message":"gone"}"#,
                #"{"type":"files.list.result","path":"/Users/demo","entries":[]}"#,
            ],
        ])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostFilesError.notFound) { _ = try await connection.filesList(path: "/gone", cursor: nil, limit: nil) }
        let page = try await connection.filesList(path: "/Users/demo", cursor: nil, limit: nil)

        #expect(page.entries.isEmpty)
    }
}
