import Foundation
import PurrdrAgentFeatures
import Testing

/// #901:工具輸出依行切塊(100 行一塊),頁界切在行中間時殘行留到下一頁。
@Suite("工具輸出:切塊")
struct ToolOutputChunkerTests {
    private static func lines(_ range: ClosedRange<Int>) -> String { range.map { "L\($0)" }.joined(separator: "\n") }

    @Test("湊滿 100 行才切一塊:250 行交出三塊(100、100、50),拼回原文")
    func splitsEveryHundredLines() throws {
        let text = Self.lines(1...250) + "\n"
        var chunker = ToolOutputChunker()
        let chunks = chunker.append(text, final: true)
        #expect(chunks.count == 3)
        #expect(try chunks.element(at: 0).split(separator: "\n").count == ToolOutputChunker.linesPerChunk)
        #expect(try chunks.element(at: 1).split(separator: "\n").count == ToolOutputChunker.linesPerChunk)
        #expect(try chunks.element(at: 2).split(separator: "\n").count == 50)
        #expect(chunks.joined() == text)
    }

    @Test("不是最後一頁:不足一塊的行先留著,不交出")
    func holdsPartialChunkUntilFinal() {
        var chunker = ToolOutputChunker()
        #expect(chunker.append(Self.lines(1...30) + "\n", final: false).isEmpty)
        let rest = chunker.append(Self.lines(31...60) + "\n", final: true)
        #expect(rest.joined() == Self.lines(1...60) + "\n")
    }

    @Test("頁界切在行中間:殘行接到下一頁,不在行中間斷開")
    func carriesPartialLineAcrossPages() {
        var chunker = ToolOutputChunker()
        var out = chunker.append("abc\nde", final: false)
        out += chunker.append("f\nghi", final: true)
        #expect(out.joined() == "abc\ndef\nghi")
    }

    @Test("沒有結尾換行的最後一行照原樣,不多補換行")
    func noTrailingNewlineStaysAsIs() {
        var chunker = ToolOutputChunker()
        #expect(chunker.append("a\nb", final: true).joined() == "a\nb")
    }

    @Test("空字串沒有區塊")
    func emptyHasNoChunks() {
        var chunker = ToolOutputChunker()
        #expect(chunker.append("", final: true).isEmpty)
    }
}
