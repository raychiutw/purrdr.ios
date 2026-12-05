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
        // #783 收尾:方案用量、主題、git、取檔、slash、主機檔案長駐讀取、推播外掛的 SSH 腳本版本。
        "src/PurrdrSSH/ClaudePlanUsageHost.swift",
        "src/PurrdrSSH/AntigravityPlanUsageHost.swift",
        "src/PurrdrSSH/CodexPlanUsageHost.swift",
        "src/PurrdrSSH/ClaudeUsageScripts.swift",
        "src/PurrdrSSH/HostThemeHost.swift",
        "src/PurrdrSSH/SSHGitChanges.swift",
        "src/PurrdrSSH/SSHHostFileFetcher.swift",
        "src/PurrdrSSH/ClaudeSlashDiscovery.swift",
        "src/PurrdrSSH/LongRunningScriptChannel.swift",
        "src/PurrdrSSH/SSHPushPluginInstaller.swift",
        "src/PurrdrCore/HostFileFetchScript.swift",
        "src/PurrdrCore/ClaudeSlashCommand.swift",
        "src/PurrdrDemo/DemoSlash.swift",
        // #869:還原舊公鑰改走 authorized_key.restore,SSH 層的主機檔案讀寫與 Windows stdin stub 一併拿掉。
        "src/PurrdrSSH/AuthorizedKeyInstaller.swift",
        "src/PurrdrSSH/ReversibleHostWrite.swift",
        "src/PurrdrSSH/HostFiles.swift",
        "src/PurrdrSSH/WindowsScripts.swift",
        "src/PurrdrCore/HostFileScript.swift",
        "src/PurrdrCore/HostFileRequest.swift",
    ]

    /// 從 purrdr.host 同步、由 codegen 產生的協定型別(不能手改):schema 的說明文字提到舊 app 的型別名稱,不算使用。
    private static let generatedFiles: Set<String> = ["HostServiceProtocol.swift"]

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
        // #783 收尾
        #"\bClaudePlanUsageHost\b"#,
        #"\bAntigravityPlanUsageHost\b"#,
        #"\bCodexPlanUsageHost\b"#,
        #"\bClaudeUsageScripts\b"#,
        #"\bHostThemeHost\b"#,
        #"\bSSHGitChanges\b"#,
        #"\bGitChangesCommand\b"#,
        #"\bSSHHostFileFetcher\b"#,
        #"\bHostFileFetchScript\b"#,
        #"\bClaudeSlashDiscovery\b"#,
        #"\bClaudeSlashCommand\b"#,
        #"\bLongRunningScriptChannel\b"#,
        #"\bSSHPushPluginInstaller\b"#,
        #"\bsshInstaller\("#,
        #"HostFiles\.longRunning"#,
        #"HostFileScript\.(follow|followInvocation|followRequest|readIfChanged|newest)\b"#,
        #"ExecSessionTerminalTransport|PaneTerminalConnection\(session:"#,
        #"PlanUsageSource\.(claude|codex|antigravity)\(channel"#,
        // #869
        #"\bAuthorizedKeyInstaller\b"#,
        #"\bReversibleHostWrite\b"#,
        #"\bHostFileScript\b"#,
        #"\bHostFileRequest\b"#,
        #"\bWindowsScripts\b"#,
        #"\bstdinStub\b"#,
        #"\bWindowsExecSession\b"#,
        #"WindowsScripts\.(hostFileFetch|hostFileFetchScript|hostFileFollow|hostFileReadIfChanged|hostFileNewest|gitChanges|slashDiscover|slashManifests|slashScan|pushPairings|pushTest)\b"#,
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
        for case let file as URL in files where file.pathExtension == "swift" && !Self.generatedFiles.contains(file.lastPathComponent) {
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
