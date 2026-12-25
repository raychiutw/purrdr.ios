import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機檔案管理的唯讀操作(#1137、purrdr.host#304):`files.roots`、`files.list`、`files.download` 經主機服務連線。
/// 這裡驗證經 codegen 協定型別送出的欄位、回應的解讀、`files_*` 錯誤碼對應。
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
        #expect(try sent.element(at: 0)["version"] == nil)
        #expect(try sent.element(at: 0)["offset"] as? Int == 0)
        #expect(try sent.element(at: 0)["length"] as? Int == 1024)
        #expect(try sent.element(at: 1)["version"] as? String == "v1")
    }

    @Test("files_* 錯誤碼對應到 HostFileManagementError;不認得的碼對應 .other")
    func errorCodes() async throws {
        let codes: [(String, HostFileManagementError)] = [
            ("files_out_of_scope", .outOfScope), ("files_not_found", .notFound), ("files_not_directory", .notDirectory),
            ("files_not_file", .notFile), ("files_version_mismatch", .versionMismatch), ("files_too_large", .tooLarge),
            ("files_permission_denied", .permissionDenied), ("files_unsupported", .unsupported),
            ("files_future_code", .other(code: "unrecognized", message: "boom")),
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

        await #expect(throws: HostFileManagementError.notFound) { _ = try await connection.filesList(path: "/gone", cursor: nil, limit: nil) }
        let page = try await connection.filesList(path: "/Users/demo", cursor: nil, limit: nil)

        #expect(page.entries.isEmpty)
    }
}

/// 文字檔編輯(#1140、purrdr.host#304):`files.text.read`、`files.text.write` 的線上格式與錯誤碼。
@Suite("HTTPS 主機文字檔編輯")
struct HTTPSHostTextEditingTests {
    private static func start(_ replies: [String: [String]]) async throws -> FakeHostService {
        try await FakeHostService.start(.init(fileReplies: replies))
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    @Test("files.text.read:送路徑,回文字、版本與大小")
    func read() async throws {
        let service = try await Self.start([
            "files.text.read": [#"{"type":"files.text.read.result","path":"/Users/demo/a.txt","text":"héllo\n","version":"7-99","size":7}"#],
        ])
        defer { Task { await service.stop() } }

        let file = try await Self.connection(service).filesTextRead(path: "/Users/demo/a.txt")

        #expect(file == HostTextFile(path: "/Users/demo/a.txt", text: "héllo\n", version: "7-99", size: 7))
        let sent = try #require(service.messages(ofType: "files.text.read").first)
        #expect(sent["path"] as? String == "/Users/demo/a.txt")
    }

    @Test("files.text.write:帶 expected_version;status written 回新版本")
    func writeWithVersion() async throws {
        let service = try await Self.start([
            "files.text.write": [#"{"type":"files.text.write.result","path":"/Users/demo/a.txt","status":"written","version":"8-100","size":8}"#],
        ])
        defer { Task { await service.stop() } }

        let outcome = try await Self.connection(service).filesTextWrite(path: "/Users/demo/a.txt", text: "new", expectedVersion: "7-99")

        #expect(outcome == .written(version: "8-100", size: 8))
        let sent = try #require(service.messages(ofType: "files.text.write").first)
        #expect(sent["text"] as? String == "new")
        #expect(sent["expected_version"] as? String == "7-99")
    }

    @Test("files.text.write:不帶版本是新增檔案,不送 expected_version")
    func writeNewFile() async throws {
        let service = try await Self.start([
            "files.text.write": [#"{"type":"files.text.write.result","path":"/Users/demo/b.txt","status":"written","version":"3-1","size":3}"#],
        ])
        defer { Task { await service.stop() } }

        _ = try await Self.connection(service).filesTextWrite(path: "/Users/demo/b.txt", text: "abc", expectedVersion: nil)

        let sent = try #require(service.messages(ofType: "files.text.write").first)
        #expect(sent["expected_version"] == nil)
    }

    @Test("files.text.write:version_mismatch 是結果、不是錯誤,帶目前版本")
    func versionMismatchIsAResult() async throws {
        let service = try await Self.start([
            "files.text.write": [#"{"type":"files.text.write.result","path":"/Users/demo/a.txt","status":"version_mismatch","version":"9-101","size":20}"#],
        ])
        defer { Task { await service.stop() } }

        let outcome = try await Self.connection(service).filesTextWrite(path: "/Users/demo/a.txt", text: "x", expectedVersion: "7-99")

        #expect(outcome == .versionMismatch(currentVersion: "9-101", size: 20))
    }

    @Test("錯誤碼:files_not_utf8、files_too_large、files_already_exists")
    func errors() async throws {
        let service = try await Self.start([
            "files.text.read": [
                #"{"type":"error","code":"files_not_utf8","message":"not utf-8"}"#,
                #"{"type":"error","code":"files_too_large","message":"too large"}"#,
            ],
            "files.text.write": [#"{"type":"error","code":"files_already_exists","message":"exists"}"#],
        ])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostTextError.notUTF8) { try await connection.filesTextRead(path: "/Users/demo/a.bin") }
        await #expect(throws: HostFileManagementError.tooLarge) { try await connection.filesTextRead(path: "/Users/demo/big.txt") }
        await #expect(throws: HostTextError.alreadyExists) {
            try await connection.filesTextWrite(path: "/Users/demo/a.txt", text: "x", expectedVersion: nil)
        }
    }
}
