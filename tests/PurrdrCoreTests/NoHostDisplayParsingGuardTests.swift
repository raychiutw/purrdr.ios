import Foundation
import Testing

/// 主機端顯示欄位的守門(spec #1401、ADR-0037):上傳標記與路徑行、工具與模型顯示名稱、預設標題、核准預覽的排版,
/// 一律由主機算好經協定送來;`src/` 不能再有比對 Agent 文字的解析入口。測試替身扮演主機用的實作在 `tests/PurrdrTestSupport`。
@Suite("主機顯示欄位守門", .timeLimit(.minutes(1)))
struct NoHostDisplayParsingGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static let patterns = [
        #"\bUploadedImages\.(extract|filePaths|removingFilePaths|isUploadFilePath|isUploadPath)\b"#,
        #"\[Image #"#,
        #"\[Image: source: "#,
        #"\bdisplayName\(ofTool\b"#,
        #"\bdisplayName\(ofModel\b"#,
        #"hasPrefix\("claude-"\)"#,
        #"hasPrefix\("mcp__"\)"#,
        #"\bisDefaultTerminalTitle\b"#,
        #"\bcontainsUUIDPrefix\b"#,
        #"\bTitleRule\b"#,
        #"\bApprovalText\.(inputPreview|patchPaths)\b"#,
        #"\bAgent\.sessionTitle\b"#,
    ]

    @Test("src 沒有比對上傳標記、工具與模型名稱、預設標題、核准預覽的程式")
    func noDisplayParsingInSources() throws {
        let compiled = CompiledPatterns(Self.patterns)
        var offenders: [String] = []
        // HostServiceProtocol.swift 是 codegen 產生的協定型別,文件註解會提到標記字串。
        for source in try SourceTree.swiftSources(under: Self.root.appending(path: "src"))
        where source.url.lastPathComponent != "HostServiceProtocol.swift" {
            for pattern in compiled.matches(in: source.text) {
                offenders.append("\(source.url.lastPathComponent): \(pattern)")
            }
        }
        #expect(offenders.isEmpty, "仍有 Agent 文字比對:\(offenders)")
    }
}
