import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 上傳到使用者選的資料夾(#783、purrdr.host#174):`HTTPSHostConnection` 以 `folder.upload.start`／`folder.upload.chunk`
/// 實作 `FolderUploading`;offset 與 received 以「傳輸 bytes」計,收滿回實際路徑與 `renamed`。
@Suite("HTTPS 資料夾上傳")
struct HTTPSFolderUploadTests {
    /// 主機端的記憶體實作:記每個上傳收到的 bytes,收滿回路徑;`rename` 為真時模擬同名自動改名。
    final class Host: @unchecked Sendable {
        private let lock = NSLock()
        private var received: [String: Data] = [:]
        private var meta: [String: (folder: String, name: String)] = [:]
        var rename = false
        var expectedTransfer = Int.max

        func handle(_ message: HostServiceProtocol.ClientMessage) -> [HostServiceProtocol.ServerMessage] {
            lock.lock()
            defer { lock.unlock() }
            switch message {
            case .folderUploadStart(let start):
                received[start.requestId] = Data()
                meta[start.requestId] = (start.folder, start.name)
                return [.folderUploadStartResult(.init(requestId: start.requestId, uploadId: start.requestId))]
            case .folderUploadChunk(let chunk):
                received[chunk.uploadId, default: Data()].append(Data(base64Encoded: chunk.bytes) ?? Data())
                let total = received[chunk.uploadId]?.count ?? 0
                let target = meta[chunk.uploadId]
                let finished = total >= expectedTransfer
                let name = rename ? (target?.name ?? "") + " (1)" : (target?.name ?? "")
                return [.folderUploadChunkResult(.init(
                    requestId: chunk.requestId, uploadId: chunk.uploadId, received: total,
                    path: finished ? "\(target?.folder ?? "")/\(name)" : nil, renamed: finished ? rename : nil))]
            default: return []
            }
        }

        var bytes: [Data] {
            lock.lock()
            defer { lock.unlock() }
            return Array(received.values)
        }
    }

    private static let features = ["folder_upload", "pane_presence"]

    private static func connection(_ host: Host, features: [String] = features) -> (HTTPSHostConnection, InMemoryHostService) {
        let service = InMemoryHostService(features: features) { host.handle($0) }
        return (HTTPSHostConnection(transport: service, deviceToken: { "token" }), service)
    }

    @Test("identity:start 帶 folder、name、size、transfer_size,內容分塊送、offset 以傳輸 bytes 計,回路徑與 renamed")
    func identityUpload() async throws {
        let host = Host()
        let payload = Data((0..<(1_048_576 + 13)).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        host.expectedTransfer = payload.count
        let (connection, service) = Self.connection(host)

        let outcome = try await connection.uploadToFolder(
            FolderUpload(folder: "/Users/demo/docs", name: "a.txt", originalSize: payload.count, encoding: .identity, transferSize: payload.count),
            payload: payload)

        #expect(outcome == FolderUploadOutcome(path: "/Users/demo/docs/a.txt", renamed: false))
        #expect(host.bytes == [payload])
        guard case .folderUploadStart(let s) = try #require(service.requests(of: "folder.upload.start").first) else {
            Issue.record("not start")
            return
        }
        #expect(s.folder == "/Users/demo/docs" && s.name == "a.txt" && s.size == payload.count)
        #expect(s.encoding == .identity && s.transferSize == payload.count)
        let offsets = service.requests(of: "folder.upload.chunk").compactMap { message -> Int? in
            if case .folderUploadChunk(let chunk) = message { chunk.offset } else { nil }
        }
        #expect(offsets == [0, 1_048_576])
    }

    @Test("gzip:size 是解壓後大小、transfer_size 與 offset 是傳輸 bytes")
    func gzipUploadUsesTransferBytes() async throws {
        let host = Host()
        let payload = Data(repeating: 0x1F, count: 300)
        host.expectedTransfer = payload.count
        let (connection, service) = Self.connection(host)

        _ = try await connection.uploadToFolder(
            FolderUpload(folder: "/f", name: "log.txt", originalSize: 5_000, encoding: .gzip, transferSize: payload.count), payload: payload)

        guard case .folderUploadStart(let s) = try #require(service.requests(of: "folder.upload.start").first) else { return }
        #expect(s.size == 5_000 && s.encoding == .gzip && s.transferSize == 300)
    }

    @Test("同名自動改名:renamed 與實際路徑照主機回的")
    func renamedByHost() async throws {
        let host = Host()
        host.rename = true
        host.expectedTransfer = 3
        let (connection, _) = Self.connection(host)
        let outcome = try await connection.uploadToFolder(
            FolderUpload(folder: "/f", name: "a.txt", originalSize: 3, encoding: .identity, transferSize: 3), payload: Data("abc".utf8))
        #expect(outcome == FolderUploadOutcome(path: "/f/a.txt (1)", renamed: true))
    }

    @Test("主機沒宣告 folder_upload:要求更新主機服務、不送任何上傳訊息")
    func requiresFeature() async throws {
        let host = Host()
        let (connection, service) = Self.connection(host, features: [])
        await #expect(throws: HostServiceError.self) {
            _ = try await connection.uploadToFolder(
                FolderUpload(folder: "/f", name: "a", originalSize: 1, encoding: .identity, transferSize: 1), payload: Data([1]))
        }
        #expect(service.requests(of: "folder.upload.start").isEmpty)
    }

    @Test("錯誤碼對應核心的錯誤型別(畫面說明用)", arguments: [
        (HostServiceProtocol.ErrorCode.directoryNotFound, HostFolderError.cannotOpen("")),
        (.directoryNotAllowed, .notAllowed),
        (.uploadTooLarge, .tooLarge),
        (.invalidMessage, .invalidName),
    ])
    func errorMapping(code: HostServiceProtocol.ErrorCode, expected: HostFolderError) async throws {
        let host = Host()
        let (connection, service) = Self.connection(host)
        service.fail("folder.upload.start", code: code, message: "")
        do {
            _ = try await connection.uploadToFolder(
                FolderUpload(folder: "/f", name: "a", originalSize: 1, encoding: .identity, transferSize: 1), payload: Data([1]))
            Issue.record("應該丟錯")
        } catch let error as HostFolderError {
            #expect(error == expected)
        }
    }

    @Test("唯讀裝置:回 read_only_device 原樣丟出")
    func readOnly() async throws {
        let host = Host()
        let (connection, service) = Self.connection(host)
        service.fail("folder.upload.start", code: .readOnlyDevice)
        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await connection.uploadToFolder(
                FolderUpload(folder: "/f", name: "a", originalSize: 1, encoding: .identity, transferSize: 1), payload: Data([1]))
        }
    }
}

extension HTTPSFolderUploadTests {
    @Test("磁碟滿了、檔案正在使用:與 files.* 同一套錯誤型別,開始與分塊途中都一樣", arguments: [
        ("folder.upload.start", HostServiceProtocol.ErrorCode.filesDiskFull, HostFileManagementError.diskFull),
        ("folder.upload.start", .filesInUse, .inUse),
        ("folder.upload.chunk", .filesDiskFull, .diskFull),
    ])
    func hostFileFailures(message: String, code: HostServiceProtocol.ErrorCode, expected: HostFileManagementError) async {
        let host = Host()
        let (connection, service) = Self.connection(host)
        service.fail(message, code: code, message: "")
        await #expect(throws: expected) {
            _ = try await connection.uploadToFolder(
                FolderUpload(folder: "/f", name: "a", originalSize: 1, encoding: .identity, transferSize: 1), payload: Data([1]))
        }
    }
}
