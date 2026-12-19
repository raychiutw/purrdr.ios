import Foundation
@testable import PurrdrCore
import PurrdrTestSupport
import Testing

/// 內建清單對照真實錄製的選單(purrdr.host integration/0.28.0 的 fixtures,#1509):
/// 內建指令(與 agy 的內建 skill)等於錄製裡的項目;錄製裡 agy 的 sample-skill-NN 是使用者 skill,不算。
@Suite("固定 slash 清單對照錄製的選單")
struct SlashMenuRecordingTests {
    private static func names(in recording: String) -> [String] {
        recording.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("/") else { return nil }
            return line.dropFirst().split(whereSeparator: \.isWhitespace).first.map(String.init)
        }
    }

    @Test("Codex 0.178.0:內建清單等於錄製的選單")
    func codexMatchesRecording() {
        let recorded = Self.names(in: Fixtures.slashMenu("codex-0.178.0"))
        #expect(recorded.count > 40)
        #expect(SlashMenuSource.codexCommands.map(\.name) == recorded)
    }

    @Test("Antigravity 1.6.1:內建清單等於錄製的選單(不含使用者 skill)")
    func antigravityMatchesRecording() {
        let recorded = Self.names(in: Fixtures.slashMenu("antigravity-1.6.1")).filter { !$0.hasPrefix("sample-skill-") }
        #expect(recorded.count > 40)
        #expect(SlashMenuSource.antigravityCommands.map(\.name) == recorded)
    }

    @Test("去重的鍵含前綴:/foo 與 $foo 是兩個項目,同前綴同名仍只留優先序高的")
    func mergedKeepsPrefixesApart() {
        let catalog = SlashCatalog.merged([
            (.builtIn, SlashCommand(name: "foo", summary: "slash")),
            (.user, SlashCommand(name: "foo", summary: "dollar", prefix: "$")),
            (.user, SlashCommand(name: "foo", summary: "dup", prefix: "$")),
        ], isComplete: true)
        let all = catalog.sections.flatMap(\.commands)
        #expect(all.map { $0.prefix + $0.name }.sorted() == ["$foo", "/foo"])
    }
}
