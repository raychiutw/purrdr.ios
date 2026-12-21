import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import SwiftTerm
import Testing

/// 本機 scrollback 能保存多深(#1377):重播餵進模擬器後,主機交來的每一行歷史都要在本機 buffer 裡,不被模擬器截短。
@MainActor
@Suite("Pane 終端機:本機 scrollback 深度")
struct TerminalScrollbackDepthTests {
    final class Delegate: TerminalDelegate {
        func send(source: Terminal, data: ArraySlice<UInt8>) {}
    }

    static func replay(history: Int, columns: Int = 50, rows: Int = 30) -> TerminalReplay {
        let text = (1...history).map { "h\($0)\r\n" }.joined() + "screen"
        return TerminalReplay(columns: columns, rows: rows, bytes: Data(text.utf8))
    }

    /// 與 `PaneTerminalView.makeUIView` 相同的建立方式:預設選項,再 `changeScrollback`。
    static func terminal(phoneColumns: Int = 40, phoneRows: Int = 12) -> Terminal {
        var options = TerminalOptions.default
        options.cols = phoneColumns
        options.rows = phoneRows
        let terminal = Terminal(delegate: Delegate(), options: options)
        terminal.changeScrollback(PaneTerminalModel.scrollbackLines)
        return terminal
    }

    @Test("主機交來 1,383 行歷史,本機 buffer 從最舊到最新都在")
    func fullHistoryIsKept() {
        let terminal = Self.terminal()
        terminal.feedReplay(Self.replay(history: 1_383))
        let text = String(decoding: terminal.getBufferAsData(), as: UTF8.self)
        #expect(text.contains("h1\n") || text.contains("h1\r"), "最舊一行")
        #expect(text.contains("h1383"), "最新一行")
    }

    @Test("上限邊界:10,000 行歷史全保留")
    func tenThousandLines() {
        let terminal = Self.terminal()
        terminal.feedReplay(Self.replay(history: 10_000))
        let text = String(decoding: terminal.getBufferAsData(), as: UTF8.self)
        #expect(text.contains("h1\n") || text.contains("h1\r"))
        #expect(text.contains("h10000"))
    }
}
