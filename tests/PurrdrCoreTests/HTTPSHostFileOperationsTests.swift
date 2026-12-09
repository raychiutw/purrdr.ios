import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機檔案管理的寫入類操作(#1141、purrdr.host#304):`files.delete`／`rename`／`mkdir`／`move`／`copy` 經主機服務連線。
/// 協定型別還沒 vendor 同步,這裡驗證暫用的原始 JSON 路徑:送出的欄位、逐項結果的解讀、同名拒絕與唯讀裝置的錯誤。
@Suite("HTTPS 主機檔案管理:寫入類操作")
struct HTTPSHostFileOperationsTests {
    private static func start(_ replies: [String: [String]]) async throws -> FakeHostService {
        try await FakeHostService.start(.init(fileReplies: replies))
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    @Test("files.delete 的 dry_run:送出 paths 與 dry_run,回每項的檔案與資料夾數")
    func deleteDryRun() async throws {
        let service = try await Self.start([
            "files.delete": [
                #"{"type":"files.delete.result","results":[{"path":"/Users/demo/ledger","ok":true,"files":12,"directories":3},{"path":"/Users/demo/a.txt","ok":true,"files":1,"directories":0}]}"#,
            ],
        ])
        defer { Task { await service.stop() } }

        let results = try await Self.connection(service).filesDelete(paths: ["/Users/demo/ledger", "/Users/demo/a.txt"], dryRun: true)

        let sent = try #require(service.messages(ofType: "files.delete").first)
        #expect(sent["paths"] as? [String] == ["/Users/demo/ledger", "/Users/demo/a.txt"])
        #expect(sent["dry_run"] as? Bool == true)
        #expect(HostFileDeletePreview(results: results) == HostFileDeletePreview(files: 13, directories: 3))
    }

    @Test("files.delete 真的刪除:不帶 dry_run;逐項結果有成功也有失敗,失敗帶錯誤碼")
    func deleteBatchReportsEachItem() async throws {
        let service = try await Self.start([
            "files.delete": [
                #"{"type":"files.delete.result","results":[{"path":"/Users/demo/a.txt","ok":true},{"path":"/Users/demo/b.txt","ok":false,"error_code":"files_permission_denied"}]}"#,
            ],
        ])
        defer { Task { await service.stop() } }

        let results = try await Self.connection(service).filesDelete(paths: ["/Users/demo/a.txt", "/Users/demo/b.txt"], dryRun: false)

        let sent = try #require(service.messages(ofType: "files.delete").first)
        #expect(sent["dry_run"] == nil)
        #expect(results.map(\.ok) == [true, false])
        #expect(results[1].errorCode == "files_permission_denied")
        let outcome = HostFileBatchOutcome(results: results)
        #expect(!outcome.isCompleteSuccess)
        #expect(outcome.failures.map(\.path) == ["/Users/demo/b.txt"])
    }

    @Test("files.rename:送出 path 與 new_name,回新路徑")
    func rename() async throws {
        let service = try await Self.start([
            "files.rename": [#"{"type":"files.rename.result","path":"/Users/demo/a.txt","new_path":"/Users/demo/b.txt"}"#],
        ])
        defer { Task { await service.stop() } }

        let newPath = try await Self.connection(service).filesRename(path: "/Users/demo/a.txt", newName: "b.txt")

        #expect(newPath == "/Users/demo/b.txt")
        let sent = try #require(service.messages(ofType: "files.rename").first)
        #expect(sent["path"] as? String == "/Users/demo/a.txt")
        #expect(sent["new_name"] as? String == "b.txt")
    }

    @Test("files.mkdir:送出路徑,回新資料夾的路徑")
    func mkdir() async throws {
        let service = try await Self.start([
            "files.mkdir": [#"{"type":"files.mkdir.result","path":"/Users/demo/new"}"#],
        ])
        defer { Task { await service.stop() } }

        let path = try await Self.connection(service).filesMkdir(path: "/Users/demo/new")

        #expect(path == "/Users/demo/new")
        #expect(service.messages(ofType: "files.mkdir").first?["path"] as? String == "/Users/demo/new")
    }

    @Test("files.move 與 files.copy:送出 paths 與 destination_directory,成功的項目帶落地路徑")
    func moveAndCopy() async throws {
        let item = #"{"type":"files.RESULT.result","results":[{"path":"/Users/demo/a.txt","ok":true,"destination_path":"/srv/data/a.txt"}]}"#
        let service = try await Self.start([
            "files.move": [item.replacingOccurrences(of: "RESULT", with: "move")],
            "files.copy": [item.replacingOccurrences(of: "RESULT", with: "copy")],
        ])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        let moved = try await connection.filesMove(paths: ["/Users/demo/a.txt"], destinationDirectory: "/srv/data")
        let copied = try await connection.filesCopy(paths: ["/Users/demo/a.txt"], destinationDirectory: "/srv/data")

        #expect(moved.first?.destinationPath == "/srv/data/a.txt")
        #expect(copied.first?.destinationPath == "/srv/data/a.txt")
        for type in ["files.move", "files.copy"] {
            let sent = try #require(service.messages(ofType: type).first)
            #expect(sent["paths"] as? [String] == ["/Users/demo/a.txt"])
            #expect(sent["destination_directory"] as? String == "/srv/data")
        }
    }

    @Test("同名一律拒絕:files_already_exists 是 HostFileManagementError 的 alreadyExists")
    func alreadyExists() async throws {
        let service = try await Self.start([
            "files.rename": [#"{"type":"error","code":"files_already_exists","message":"exists"}"#],
        ])
        defer { Task { await service.stop() } }

        do {
            _ = try await Self.connection(service).filesRename(path: "/Users/demo/a.txt", newName: "b.txt")
            Issue.record("應該丟錯")
        } catch let error as HostFileManagementError {
            #expect(error.isAlreadyExists)
        }
    }

    @Test("唯讀裝置:寫入類訊息回 read_only_device,對應 HostServiceError.readOnlyDevice")
    func readOnlyDevice() async throws {
        let service = try await Self.start([
            "files.mkdir": [#"{"type":"error","code":"read_only_device","message":"read only"}"#],
            "files.delete": [#"{"type":"error","code":"read_only_device","message":"read only"}"#],
        ])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostServiceError.readOnlyDevice) { _ = try await connection.filesMkdir(path: "/Users/demo/x") }
        await #expect(throws: HostServiceError.readOnlyDevice) { _ = try await connection.filesDelete(paths: ["/Users/demo/x"], dryRun: false) }
    }

    @Test("新名稱的本機檢查:空白、含分隔符號、. 與 .. 都不行")
    func nameRules() {
        #expect(HostFileName.problem(with: "  ") == .empty)
        #expect(HostFileName.problem(with: "a/b") == .containsSeparator)
        #expect(HostFileName.problem(with: "a\\b") == .containsSeparator)
        #expect(HostFileName.problem(with: "..") == .reserved)
        #expect(HostFileName.problem(with: " notes.txt ") == nil)
        #expect(HostFileName.cleaned(" notes.txt ") == "notes.txt")
    }
}
