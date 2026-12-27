import Foundation
import PurrdrTestSupport
import Testing

/// SSH 主機操作移除的守門(#783 第四部分、#776):app 不再經 SSH 做主機操作,全部走主機服務
/// (SSH 主機經橋接 `purrdr-host-service bridge`)。SSH 只剩傳輸、登入 Shell 與主機服務的安裝。
/// 出貨的 target(`src/`)不再有 herdr 的 NDJSON wire 層、SSH 的主機連線、資料夾與上傳腳本、
/// 新增聊天資料夾腳本,也沒有「主機服務不行就退回 SSH」的路由。
/// 測試用錄製的 herdr 回應時,wire 解析層在 `tests/PurrdrTestSupport`(`HerdrFixtureWire.swift`),不在 `src/`。
@Suite("SSH 主機操作守門")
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

    /// 只編譯一次(#913)。
    private static let compiled = CompiledPatterns(patterns)

    @Test("src 沒有 SSH 主機操作的檔案")
    func operationFilesAreGone() {
        for file in Self.forbiddenFiles {
            #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: file).path), "\(file) 還在")
        }
    }

    @Test("src 沒有任何地方使用或提到 SSH 主機操作")
    func noSSHOperationsInSources() throws {
        var offenders: [String] = []
        for source in try SourceTree.swiftSources(under: Self.root.appending(path: "src")) where !Self.generatedFiles.contains(source.url.lastPathComponent) {
            for pattern in Self.compiled.matches(in: source.text) {
                offenders.append("\(source.url.lastPathComponent): \(pattern)")
            }
        }
        #expect(offenders.isEmpty, "仍有 SSH 主機操作:\(offenders)")
    }

    @Test("herdr 的 bridge 只剩 Demo 主機內部的模擬;出貨的連線不開 bridge")
    func bridgeOnlyInsideDemo() throws {
        var offenders: [String] = []
        for source in try SourceTree.swiftSources(under: Self.root.appending(path: "src")) {
            guard !source.url.path.contains("/src/PurrdrDemo/") else { continue }
            if source.contains("HerdrCommand.bridge(") { offenders.append(source.url.lastPathComponent) }
        }
        #expect(offenders.isEmpty, "Demo 以外仍開 herdr bridge:\(offenders)")
    }

    /// `relay.access` 已從 app 移除(使用者 2026-12-16 決定):中繼的設定與換金鑰完全獨立,不經 HTTPS／SSH 讀主機的中繼資訊。
    /// 只剩 codegen 同步來的協定型別(`HostServiceProtocol.swift`,不能手改;`.relayAccessResult` 出現在窮舉的 switch 是編譯器要求);
    /// 送請求(`.relayAccess(`)、字串 `"relay.access"`、能力 `relay_access` 與 `HostServiceFeature.relayAccess` 都不得再出現。
    @Test("app 不再呼叫 relay.access")
    func noRelayAccessCalls() throws {
        let banned = [".relayAccess(", "\"relay.access\"", "\"relay_access\"", "HostServiceFeature.relayAccess", "case relayAccess"]
        var offenders: [String] = []
        for source in try SourceTree.swiftSources(under: Self.root.appending(path: "src")) {
            guard source.url.lastPathComponent != "HostServiceProtocol.swift" else { continue }
            for token in banned where source.contains(token) { offenders.append("\(source.url.lastPathComponent): \(token)") }
        }
        #expect(offenders.isEmpty, "仍有 relay.access 呼叫:\(offenders)")
    }

    /// 控制切換由主機執行(#1407、ADR-0037):app 不再有送 `/model`、`/effort`、Shift+Tab 的切換程序、
    /// 讀面板或狀態列確認的程式,也沒有以畫面認出權限模式的解析。
    @Test("app 不再自己切換模型、effort、權限模式")
    func noAppSideControlSwitching() throws {
        let banned = [
            "readPermissionMode", "PermissionModeScreen", "readStatusLine", "AgentStatusLine", "SwitchedMode", "switchesPermissionModeByKeys",
            "permissionModeVerify", "beginChoosingModel", "finishChoosingModel", "maximumSwitchAttempts",
        ]
        var offenders: [String] = []
        for source in try SourceTree.swiftSources(under: Self.root.appending(path: "src")) where source.url.lastPathComponent != "HostServiceProtocol.swift" {
            for token in banned where source.contains(token) { offenders.append("\(source.url.lastPathComponent): \(token)") }
        }
        #expect(offenders.isEmpty, "仍有 app 端的控制切換程序:\(offenders)")
    }

    /// 主機分享整個移除(#1491、spec #1489):app 不再產生或匯入 `purrdr://host?d=…`,
    /// 加主機一律走配對 QR(`purrdr://pair`)或新增主機引導。
    @Test("app 沒有主機分享的產生與匯入")
    func noHostSharing() throws {
        let banned = [
            "HostShareLink", "SharedHost", "HostShareView", "acceptSharedPin", "shareLink(for", "sharingHost", "openShare(",
            "purrdr://host?", "case \"host\", \"pair\"", "hosts.share", "hostShare.",
        ]
        var offenders: [String] = []
        for source in try SourceTree.swiftSources(under: Self.root.appending(path: "src")) {
            for token in banned where source.contains(token) { offenders.append("\(source.url.lastPathComponent): \(token)") }
        }
        #expect(offenders.isEmpty, "仍有主機分享的程式:\(offenders)")
        #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: "src/PurrdrCore/HostShareLink.swift").path))
    }
}
