import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 主機資料夾:上傳(行為規格 F13、#783)。大小、檔名與壓縮的決定在 app 端,傳輸本身是主機服務的 `folder.upload.*`
/// (見 `HTTPSFolderUploadTests`);這裡用記錄送出內容的傳輸替身斷言「app 端決定了什麼、送了什麼」。
@Suite("主機資料夾")
struct HostFoldersTests {
    /// 記下收到的上傳參數與傳輸 bytes,回傳設定好的結果。
    final class RecordingUploader: FolderUploading, @unchecked Sendable {
        private let lock = NSLock()
        private var sent: [(upload: FolderUpload, payload: Data)] = []
        var outcome: FolderUploadOutcome?
        var failure: (any Error)?

        var uploads: [(upload: FolderUpload, payload: Data)] { lock.withLock { sent } }

        func uploadToFolder(_ upload: FolderUpload, payload: Data) async throws -> FolderUploadOutcome {
            lock.withLock { sent.append((upload, payload)) }
            if let failure { throw failure }
            return outcome ?? FolderUploadOutcome(path: "\(upload.folder)/\(upload.name)", renamed: false)
        }
    }

    @Test("超過 25 MB 拒絕上傳(以原始大小判斷，壓得再小也一樣),什麼都不送")
    func rejectsUploadOverLimit() async throws {
        let uploader = RecordingUploader()
        let folders = HostFolders(transport: uploader, deflate: FixedDeflate(output: Data(count: 1)))

        await #expect(throws: HostFolderError.tooLarge) {
            _ = try await folders.upload(Data(count: HostFolders.maximumUploadSize + 1), named: "big.bin", to: "/Users/demo")
        }
        #expect(uploader.uploads.isEmpty)
    }

    @Test("放寬單檔上限(主機檔案管理 #1138):25 MB 以上照送,超過放寬後的上限仍拒絕")
    func customMaximumSize() async throws {
        let uploader = RecordingUploader()
        let folders = HostFolders(transport: uploader, maximumSize: 30_000_000)

        _ = try await folders.upload(Data(count: HostFolders.maximumUploadSize + 1), named: "big.bin", to: "/Users/demo")
        #expect(uploader.uploads.count == 1)

        await #expect(throws: HostFolderError.tooLarge) {
            _ = try await folders.upload(Data(count: 30_000_001), named: "huge.bin", to: "/Users/demo")
        }
        #expect(uploader.uploads.count == 1)
    }

    @Test("上傳進度:開始前回報 0,傳輸替身回報的進度原樣轉給呼叫端")
    func reportsProgress() async throws {
        final class Log: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [[Int]] = []
            func add(_ sent: Int, _ total: Int) { lock.withLock { values.append([sent, total]) } }
            var all: [[Int]] { lock.withLock { values } }
        }
        struct ProgressUploader: FolderUploading {
            func uploadToFolder(_ upload: FolderUpload, payload: Data) async throws -> FolderUploadOutcome {
                FolderUploadOutcome(path: "\(upload.folder)/\(upload.name)", renamed: false)
            }

            func uploadToFolder(
                _ upload: FolderUpload, payload: Data, progress: (@Sendable (Int, Int) -> Void)?
            ) async throws -> FolderUploadOutcome {
                progress?(payload.count / 2, payload.count)
                progress?(payload.count, payload.count)
                return try await uploadToFolder(upload, payload: payload)
            }
        }
        let log = Log()
        let folders = HostFolders(transport: ProgressUploader())

        _ = try await folders.upload(Data(count: 100), named: "a.bin", to: "/Users/demo") { sent, total in log.add(sent, total) }

        #expect(log.all == [[0, 100], [50, 100], [100, 100]])
    }

    @Test("檔名不可為空、`.`、`..`,不可含 `/`、NUL、換行;什麼都不送")
    func rejectsInvalidNames() async throws {
        let uploader = RecordingUploader()
        let folders = HostFolders(transport: uploader)

        for name in ["", ".", "..", "a/b", "/", "a\u{0}b", "a\nb"] {
            await #expect(throws: HostFolderError.invalidName, "\(name)") {
                _ = try await folders.upload(Data("x".utf8), named: name, to: "/Users/demo")
            }
        }
        #expect(uploader.uploads.isEmpty)
    }

    @Test("上傳的資料夾必須是絕對路徑")
    func requiresAbsoluteFolder() async throws {
        let uploader = RecordingUploader()
        await #expect(throws: HostFolderError.cannotOpen("docs")) {
            _ = try await HostFolders(transport: uploader).upload(Data("x".utf8), named: "a.txt", to: "docs")
        }
        #expect(uploader.uploads.isEmpty)
    }

    @Test("Windows 的絕對路徑(C:\\…)也是絕對路徑,原樣交給主機服務")
    func acceptsWindowsAbsoluteFolder() async throws {
        let uploader = RecordingUploader()

        let outcome = try await HostFolders(transport: uploader).upload(Data("123".utf8), named: "r.pdf", to: #"C:\Users\demo\Desktop"#)

        #expect(uploader.uploads.first?.upload.folder == #"C:\Users\demo\Desktop"#)
        #expect(outcome.path.hasSuffix("r.pdf"))
    }

    @Test("一般檔案壓得小時以 gzip 傳輸:帶原始大小、gzip 與傳輸大小,傳輸 bytes 解開與原檔相同")
    func uploadsGzipWhenSmaller() async throws {
        let uploader = RecordingUploader()
        let original = TestUploadData.letters(count: 300_000)

        let outcome = try await HostFolders(transport: uploader, deflate: StandardRawDeflate())
            .upload(original, named: "build.log", to: "/Users/demo")

        #expect(outcome == FolderUploadOutcome(path: "/Users/demo/build.log", renamed: false))
        let sent = try #require(uploader.uploads.first)
        #expect(sent.upload.encoding == .gzip && sent.upload.originalSize == original.count)
        #expect(sent.upload.transferSize == sent.payload.count && sent.payload.count < original.count / 10)
        #expect(try StandardGzip.decompress(sent.payload) == original)
    }

    @Test("已知壓縮格式的副檔名照原樣傳(identity),傳輸大小等於原始大小")
    func compressedExtensionStaysIdentity() async throws {
        let uploader = RecordingUploader()
        let original = TestUploadData.letters(count: 5_000)

        _ = try await HostFolders(transport: uploader, deflate: StandardRawDeflate()).upload(original, named: "photo.png", to: "/Users/demo")

        let sent = try #require(uploader.uploads.first)
        #expect(sent.upload.encoding == .identity && sent.upload.transferSize == original.count && sent.payload == original)
    }

    @Test("主機自動改名:回傳的路徑與 renamed 原樣交給呼叫端")
    func passesThroughRenamed() async throws {
        let uploader = RecordingUploader()
        uploader.outcome = FolderUploadOutcome(path: "/Users/demo/a (1).txt", renamed: true)

        let outcome = try await HostFolders(transport: uploader).upload(Data("x".utf8), named: "a.txt", to: "/Users/demo")

        #expect(outcome == FolderUploadOutcome(path: "/Users/demo/a (1).txt", renamed: true))
    }

    @Test("主機回的路徑不是絕對路徑:丟 unexpectedPath")
    func rejectsRelativeResultPath() async throws {
        let uploader = RecordingUploader()
        uploader.outcome = FolderUploadOutcome(path: "a.txt", renamed: false)

        await #expect(throws: HostFolderError.unexpectedPath("a.txt")) {
            _ = try await HostFolders(transport: uploader).upload(Data("x".utf8), named: "a.txt", to: "/Users/demo")
        }
    }
}
