import Foundation
import Testing

/// SSH 主機操作移除的守門(#783 第四部分、#776):app 不再經 SSH 做主機操作,全部走主機服務
/// (SSH 主機經橋接 `purrdr-host-service bridge`)。SSH 只剩傳輸、登入 Shell 與主機服務的安裝。
/// 出貨的 target(`src/`)不再有 herdr 的 NDJSON wire 層、SSH 的主機連線、資料夾與上傳腳本、
/// 新增聊天資料夾腳本,也沒有「主機服務不行就退回 SSH」的路由。
/// 測試用錄製的 herdr 回應時,wire 解析層在 `tests/PurrdrTestSupport`(`HerdrFixtureWire.swift`),不在 `src/`。
@Suite("SSH 主機操作守門", .timeLimit(.minutes(1)))
struct NoSSHHostOperationsGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static let forbiddenFiles = [
        "src/PurrdrCore/HerdrWire.swift",
        "src/PurrdrSSH/SSHHostConnection.swift",
        "src/PurrdrSSH/SSHTypedOperations.swift",
        "src/PurrdrSSH/SSHHostUploader.swift",
        "src/PurrdrSSH/HostFolders.swift",
        "src/PurrdrSSH/SSHNewChatFolders.swift",
        "src/PurrdrSSH/SSHResumeRequests.swift",
        "src/PurrdrSSH/SSHSessionHistory.swift",
        "src/PurrdrHTTPS/ServiceRoutedHostConnection.swift",
        "src/PurrdrHTTPS/ChatRoutedHostConnection.swift",
        "src/PurrdrDemo/DemoNewChatFolders.swift",
    ]

    /// 型別、腳本與後備路徑的名稱;註解裡提到也算(舊路徑的說明要跟著拿掉,免得誤導)。
    private static let patterns = [
        #"\bHerdrWire\b"#,
        #"\bHerdrWireClient\b"#,
        #"\bSSHHostConnection\b"#,
        #"\bSSHHostUploader\b"#,
        #"\bHostUploadCommand\b"#,
        #"\bHostFolderCommand\b"#,
        #"\bSSHNewChatFolders\b"#,
        #"\bDemoNewChatFolders\b"#,
        #"\bSSHResumeRequests\b"#,
        #"\bSSHSessionHistory\b"#,
        #"\bServiceRoutedHostConnection\b"#,
        #"\bChatRoutedHostConnection\b"#,
        #"\bHostGzipAvailability\b"#,
        #"WindowsScripts\.(hostUpload|imageUpload|upload|folderUpload|folders|folderListing|newChatFolders)\b"#,
        #"HostFolders\(channel:"#,
    ]

    @Test("src 沒有 SSH 主機操作的檔案")
    func operationFilesAreGone() {
        for file in Self.forbiddenFiles {
            #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: file).path), "\(file) 還在")
        }
    }

    @Test("src 沒有任何地方使用或提到 SSH 主機操作")
    func noSSHOperationsInSources() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.root.appending(path: "src"), includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in Self.patterns where text.range(of: pattern, options: .regularExpression) != nil {
                offenders.append("\(file.lastPathComponent): \(pattern)")
            }
        }
        #expect(offenders.isEmpty, "仍有 SSH 主機操作:\(offenders)")
    }

    @Test("herdr 的 bridge 只剩 Demo 主機內部的模擬;出貨的連線不開 bridge")
    func bridgeOnlyInsideDemo() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.root.appending(path: "src"), includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            guard !file.path.contains("/src/PurrdrDemo/") else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("HerdrCommand.bridge(") { offenders.append(file.lastPathComponent) }
        }
        #expect(offenders.isEmpty, "Demo 以外仍開 herdr bridge:\(offenders)")
    }
}
