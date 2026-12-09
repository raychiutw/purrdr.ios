import Foundation
import Testing

/// 原始碼掃描共用工具(#913):快取與預編譯的行為,以及與舊的 `range(of:options:)` 判斷一致。
@Suite("原始碼掃描共用工具")
struct SourceTreeTests {
    private static var src: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "src/PurrdrCore")
    }

    @Test("同一進程內多次掃描同一資料夾,檔案只讀一次")
    func readsEachFolderOnce() throws {
        let first = try SourceTree.swiftSources(under: Self.src)
        let readAfterFirst = SourceTree.filesRead
        let second = try SourceTree.swiftSources(under: Self.src)
        #expect(!first.isEmpty)
        #expect(second.count == first.count)
        #expect(SourceTree.filesRead == readAfterFirst, "第二次不該再讀檔")
    }

    @Test("預編譯的比對結果與逐次編譯相同,且保留清單順序")
    func compiledMatchesLegacySemantics() {
        let patterns = [#"\bFoo\b"#, #"Bar\.(a|b)\b"#, #"never"#]
        let compiled = CompiledPatterns(patterns)
        for text in ["let x: Foo", "Bar.b", "FooBar", "Foo Bar.a never", ""] {
            let legacy = patterns.filter { text.range(of: $0, options: .regularExpression) != nil }
            #expect(compiled.matches(in: text) == legacy, "\(text)")
        }
    }
}
