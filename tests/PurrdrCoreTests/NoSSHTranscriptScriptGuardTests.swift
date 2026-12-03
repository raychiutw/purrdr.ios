import Foundation
import Testing

/// SSH 對話紀錄腳本與長駐追蹤通道移除的守門(#783、ADR-0024):app 只剩一份主機協定,
/// 對話紀錄的定位、讀取、追蹤、預覽、subagent、workflow、委派都經主機服務(SSH 主機經橋接),
/// 出貨的 target(`src/`)不再有 POSIX／PowerShell 的對話紀錄腳本或 SSH 的追蹤通道。
/// 測試替身扮演主機時需要的定位放在 `tests/PurrdrTestSupport`,不在 `src/`。
@Suite("SSH 對話紀錄腳本守門", .timeLimit(.minutes(1)))
struct NoSSHTranscriptScriptGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static let forbiddenFiles = [
        "src/PurrdrSSH/SSHTranscriptFollower.swift",
        "src/PurrdrCore/TranscriptFollowProtocol.swift",
    ]

    private static let patterns = [
        #"\bTranscriptWireReader\b"#,
        #"\bSSHTranscriptFollower\b"#,
        #"\bTranscriptFollowProtocol\b"#,
        #"\benum TranscriptRequest\b"#,
        #"\bopensViaFollowChannel\b"#,
        #"\bfollowDiagnostics\b"#,
        #"func readTranscript\(_ request"#,
        #"TranscriptCommand\.(locate|window|tail|catchUp|follow|open|previews|findSubagent|readWorkflow|delegationLines)"#,
        #"\b(static let|static func) (windowScript|tailScript|catchUpScript|previewsScript|findSubagentScript|readWorkflowScript|delegationLinesScript|openScript|locateScript|claudeLocateScript)\b"#,
        #"WindowsScripts\.(window|tail|catchUp|follow|previews|findSubagent|readWorkflow|delegationLines|claudeLocate|open)\b"#,
    ]

    @Test("src 沒有 SSH 對話紀錄腳本與追蹤通道的檔案")
    func scriptFilesAreGone() {
        for file in Self.forbiddenFiles {
            #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: file).path), "\(file) 還在")
        }
    }

    @Test("src 沒有任何地方使用或定義對話紀錄腳本")
    func noTranscriptScriptsInSources() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.root.appending(path: "src"), includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in Self.patterns where text.range(of: pattern, options: .regularExpression) != nil {
                offenders.append("\(file.lastPathComponent): \(pattern)")
            }
        }
        #expect(offenders.isEmpty, "仍有對話紀錄腳本的使用:\(offenders)")
    }
}
