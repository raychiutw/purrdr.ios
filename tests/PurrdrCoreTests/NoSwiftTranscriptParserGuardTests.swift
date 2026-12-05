import Foundation
import Testing

/// Swift 對話紀錄解析器移除的守門(#819、ADR-0024):app 不解析對話紀錄,解析只在主機服務。
/// 出貨的 target(`src/`)不能再有 `ClaudeTranscriptParser` 或 Claude 對話紀錄行的解析入口;
/// 測試替身扮演主機時需要的解析放在 `tests/PurrdrTestSupport`,不在 `src/`。
@Suite("Swift 對話紀錄解析器守門", .timeLimit(.minutes(1)))
struct NoSwiftTranscriptParserGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static let forbiddenFiles = [
        "src/PurrdrCore/ClaudeTranscriptParser.swift",
        "src/PurrdrCore/ClaudeDelegationParsing.swift",
    ]

    private static let patterns = [
        #"\bClaudeTranscriptParser\b"#,
        #"\bclaudeToolResultFiles\b"#,
        #"\bTranscriptMetadata\.latest\(in:"#,
        #"mutating func update\(with line: String\)"#,
    ]

    @Test("src 沒有 Claude 對話紀錄解析器的檔案")
    func parserFilesAreGone() {
        for file in Self.forbiddenFiles {
            #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: file).path), "\(file) 還在")
        }
    }

    @Test("src 沒有任何地方使用或定義解析入口")
    func noParserEntryPointsInSources() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.root.appending(path: "src"), includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in Self.patterns where text.range(of: pattern, options: .regularExpression) != nil {
                offenders.append("\(file.lastPathComponent): \(pattern)")
            }
        }
        #expect(offenders.isEmpty, "仍有 Swift 解析器的使用:\(offenders)")
    }
}
