import Foundation
import PurrdrTestSupport
import SwiftTerm
import Testing

/// 終端機渲染固定案例(#895):把真實 herdr 錄下的 `terminal.frame`(`07-unicode-colors`:中日文全形、emoji、組合字、顏色)
/// 餵進 SwiftTerm 的 headless `Terminal`,逐格斷言內容與寬度。herdr 的 frame 以游標定位(`ESC[7;6H`)指出每段文字的欄位,
/// 它是照「全形佔 2 格、emoji 佔 2 格」算的;模擬器的寬度計算若不同,後面的字會錯位、游標位置也會偏,這裡就會紅。
@Suite
struct TerminalRenderCasesTests {
    private final class Screen: TerminalDelegate {
        lazy var terminal: Terminal = {
            var options = TerminalOptions.default
            options.cols = 40
            options.rows = 12
            return Terminal(delegate: self, options: options)
        }()

        func send(source: Terminal, data: ArraySlice<UInt8>) {}

        func feed(_ text: String) { terminal.feed(byteArray: Array(text.utf8)) }

        /// 某一列從左到右的 (字元, 格寬);全形字後面那個佔位格(寬度 0)略過。
        func cells(row: Int) -> [(String, Int)] {
            guard let line = terminal.getLine(row: row) else { return [] }
            var result: [(String, Int)] = []
            for column in 0..<terminal.cols {
                let cell = line[column]
                if cell.width == 0 { continue }
                result.append((String(terminal.getCharacter(for: cell)), Int(cell.width)))
            }
            return result
        }

        func text(row: Int) -> String {
            (terminal.getLine(row: row)?.translateToString(
                skipNullCellsFollowingWide: true, characterProvider: terminal.getCharacter(for:)
            ) ?? "").replacingOccurrences(of: " +$", with: "", options: .regularExpression)
        }
    }

    /// 錄製檔裡所有 frame 的 bytes(ANSI,base64),依序。
    private static func recordedFrames(_ name: String) throws -> [String] {
        try Fixtures.sessionControlLines(name).compactMap { line in
            let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
            guard object["type"] as? String == "terminal.frame", let encoded = object["bytes"] as? String,
                  let data = Data(base64Encoded: encoded) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
    }

    private static func replayed() throws -> Screen {
        let screen = Screen()
        for frame in try recordedFrames("07-unicode-colors.stdout.ndjson") { screen.feed(frame) }
        return screen
    }

    @Test("錄製的中文、emoji、組合字:每個字落在 herdr 指定的欄位,全形與 emoji 佔 2 格")
    func cjkEmojiAndCombiningLandOnHostColumns() throws {
        let screen = try Self.replayed()
        // 第 7 列(索引 6):`中文 🐱 é x`,herdr 的定位是 中=1、文=3、🐱=6、é=9、x=11(1 起算)。
        let cells = screen.cells(row: 6)
        #expect(cells.prefix(7).map(\.0) == ["中", "文", " ", "🐱", " ", "é", " "], "\(cells)")
        #expect(cells.prefix(4).map(\.1) == [2, 2, 1, 2], "全形、emoji 寬度:\(cells)")
        let line = try #require(screen.terminal.getLine(row: 6))
        #expect(screen.terminal.getCharacter(for: line[0]) == "中")  // index:exempt BufferLine 固定是終端機欄寬
        #expect(screen.terminal.getCharacter(for: line[2]) == "文")  // index:exempt BufferLine 固定是終端機欄寬
        #expect(screen.terminal.getCharacter(for: line[5]) == "🐱")  // index:exempt BufferLine 固定是終端機欄寬
        #expect(screen.terminal.getCharacter(for: line[8]) == "é")  // index:exempt BufferLine 固定是終端機欄寬
        #expect(screen.terminal.getCharacter(for: line[10]) == "x")  // index:exempt BufferLine 固定是終端機欄寬
        #expect(screen.text(row: 6) == "中文 🐱 é x")
    }

    @Test("錄製的中文輸入:輸入列與輸出列都是全形 2 格,最後游標停在 herdr 回報的位置")
    func cjkInputRowsAndCursor() throws {
        let screen = try Self.replayed()
        #expect(screen.text(row: 7) == "$ echo 中文輸入")
        #expect(screen.text(row: 8) == "中文輸入")
        #expect(screen.cells(row: 8).prefix(4).map(\.1) == [2, 2, 2, 2])
        // 最後一個 frame 停在 12;3(1 起算)= 第 12 列、第 3 欄。
        #expect(screen.terminal.buffer.y == 11)
        #expect(screen.terminal.buffer.x == 2)
    }

    @Test("日文與全形標點:寬度與中文一樣是 2 格(直接餵,補錄製檔沒有的字)")
    func japaneseAndFullwidthPunctuation() throws {
        let screen = Screen()
        screen.feed("\u{1B}[2J\u{1B}[1;1Hこんにちは、世界！ｱ")
        let cells = screen.cells(row: 0)
        #expect(cells.prefix(5).map(\.1) == [2, 2, 2, 2, 2])
        #expect(try cells.element(at: 5).0 == "、" && cells.element(at: 5).1 == 2)
        #expect(try cells.element(at: 8).0 == "\u{FF01}" && cells.element(at: 8).1 == 2)
        #expect(try cells.element(at: 9).1 == 1, "半形片假名 1 格:\(cells)")
        #expect(screen.terminal.buffer.x == 19)
    }
}
