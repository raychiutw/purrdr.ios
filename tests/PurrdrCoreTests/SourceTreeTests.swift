import Foundation
import PurrdrTestSupport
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

    @Test("快篩用的固定字串:只在任何命中都一定含有時才取", arguments: [
        (#"\bHerdrWire\b"#, "HerdrWire"), (#"HostFiles\.longRunning"#, "HostFiles"), (#"WindowsScripts\.(a|b)\b"#, "WindowsScripts"),
        (#"colou?r"#, "colo"), (#"abcd*"#, "abc"), (#"abcd+"#, "abcd"),
        (#"Foo|Bar"#, nil), (#"(?i)foo"#, nil), (#"\.environment"#, nil), (#"ab"#, nil), (#"[Ff]oobar"#, nil),
    ] as [(String, String?)])
    func requiredLiteral(pattern: String, literal: String?) {
        #expect(CompiledPatterns.requiredLiteral(of: pattern) == literal)
    }

    @Test("位元組搜尋:找得到、找不到、子字串與多位元組文字", arguments: [
        ("let a = Probe()", "Probe", true), ("let a = 1", "Probe", false), ("中文診斷", "文診", true),
        ("abc", "abcd", false), ("", "a", false), ("abc", "", false),
    ])
    func containsBytes(text: String, literal: String, expected: Bool) {
        #expect(text.containsBytes(literal) == expected)
        #expect(Substring(text).containsBytes(literal) == expected)
    }
}
