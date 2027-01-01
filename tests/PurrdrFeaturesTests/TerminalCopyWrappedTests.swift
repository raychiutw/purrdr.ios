import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import SwiftTerm
import Testing

/// 複製自動折行的長行(#1745):主機的 frame 逐列定位重畫,模擬器的折行記號遺失,靠主機的不折行文字(`recent_unwrapped`)併回。
/// 錄製檔來自真 herdr 0.9.5(`Fixtures/terminal-wrap`),同一時刻錄下 frame 與 herdr 自己的不折行文字。
@MainActor
@Suite("終端機複製:自動折行")
struct TerminalCopyWrappedTests {
    final class Screen: TerminalDelegate {
        let size: (cols: Int, rows: Int)
        init(cols: Int = 40, rows: Int = 24) { size = (cols, rows) }
        lazy var terminal: Terminal = {
            var options = TerminalOptions.default
            options.cols = size.cols
            options.rows = size.rows
            return Terminal(delegate: self, options: options)
        }()

        func send(source: Terminal, data: ArraySlice<UInt8>) {}

        func feed(_ text: String) { terminal.feed(text: text) }

        func play(_ name: String) {
            for line in Fixtures.terminalWrap("\(name).stdout.ndjson").split(separator: 0x0A) {
                guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                      let bytes = (object["bytes"] as? String).flatMap({ Data(base64Encoded: $0) }) else { continue }
                // 跟 app 餵模擬器的 bytes 一樣(整畫面 frame 先清畫面)。
                terminal.feed(byteArray: Array(PaneTerminalModel.emulatorBytes(of: bytes, isFull: object["full"] as? Bool == true)))
            }
        }

        func copied(hostText: String?, from: Position? = nil, to: Position? = nil) -> String {
            TerminalSoftWrap.text(terminal.softWrapRows(from: from, to: to), hostText: hostText)
        }
    }

    static func hostText(_ name: String) -> String {
        String(decoding: Fixtures.terminalWrap("\(name).recent-unwrapped.txt"), as: UTF8.self)
    }

    static func trimmed(_ text: String) -> String {
        var text = Substring(text)
        while text.last == "\n" { text.removeLast() }
        return String(text)
    }

    @Test("herdr 的 frame:整個畫面拷貝出來跟主機的不折行文字一樣(長指令、滿欄真換行、框線、全形字、折在空白)")
    func wholeScreenMatchesHost() {
        let screen = Screen()
        screen.play("40x24")
        let host = Self.hostText("40x24")

        #expect(screen.copied(hostText: host) == Self.trimmed(host))
    }

    @Test("只選那一行指令(兩列):拷貝出來是一行")
    func selectedCommandIsOneLine() {
        let screen = Screen()
        screen.play("40x24")
        // 第 3、4 列是指令的輸出。
        let text = screen.copied(hostText: Self.hostText("40x24"), from: Position(col: 0, row: 2), to: Position(col: 12, row: 3))

        #expect(text == "claude --resume 0123abcd-4567-89ef-0123-456789abcdef")
    }

    @Test("改字級或旋轉(重排加主機整畫面重畫)之後一樣")
    func resizedScreenMatchesHost() {
        let screen = Screen()
        screen.play("40x24")
        screen.terminal.resize(cols: 30, rows: 30)
        screen.play("30x30")
        let host = Self.hostText("30x30")

        // 重排後舊畫面可能有留在 scrollback 的列,只比對目前畫面。
        let top = screen.terminal.buffer.yDisp
        // 兩條一樣的框線在 30 欄各折成 30＋10:主機文字裡「上一行結尾是那 30 格、下一行開頭是那 10 格」也成立,
        // 分不出畫面上是哪一個,保留換行。
        let rule = String(repeating: "─", count: 40)
        let split = String(repeating: "─", count: 30) + "\n" + String(repeating: "─", count: 10)
        let expected = Self.trimmed(host).replacingOccurrences(of: rule, with: split)
        #expect(screen.copied(hostText: host, from: Position(col: 0, row: top), to: Position(col: 30, row: top + 29)) == expected)
    }

    @Test("重排後的重畫留下過期的折行記號:沒有主機依據也不把兩行接起來")
    func staleWrapFlagsAreIgnored() {
        let screen = Screen()
        screen.play("40x24")
        screen.terminal.resize(cols: 30, rows: 30)
        screen.play("30x30")
        let top = screen.terminal.buffer.yDisp

        let text = screen.copied(hostText: nil, from: Position(col: 0, row: top), to: Position(col: 30, row: top + 29))

        #expect(text.contains("\nnext\n"))
    }

    @Test("沒有主機依據時保留換行,不猜")
    func withoutEvidenceKeepsLineBreaks() {
        let screen = Screen()
        screen.play("40x24")

        let text = screen.copied(hostText: nil, from: Position(col: 0, row: 2), to: Position(col: 12, row: 3))

        #expect(text == "claude --resume 0123abcd-4567-89ef-0123-\n456789abcdef")
    }

    @Test("登入 Shell(原始 PTY,模擬器自己折行):不必問主機就是一行,全形字放不下也不多空白")
    func emulatorWrapNeedsNoHost() {
        let screen = Screen()
        screen.feed("echo " + String(repeating: "a", count: 50) + "\r\n" + String(repeating: "x", count: 39) + "中文\r\nnext")

        #expect(screen.copied(hostText: nil) == "echo " + String(repeating: "a", count: 50) + "\n" + String(repeating: "x", count: 39) + "中文\nnext")
    }

    @Test("來源的終端機:整畫面重畫(逐列清除再寫)後的原始輸出照樣併行")
    func sourceRepaintClearsStaleFlags() {
        let screen = Screen(cols: 10, rows: 4)
        screen.feed(String(repeating: "a", count: 15))
        let repaint = Data(("\u{1B}[1;1H\u{1B}[2Knext\u{1B}[2;1H\u{1B}[2Kls\u{1B}[3;1H" + String(repeating: "b", count: 12)).utf8)
        screen.terminal.feed(byteArray: Array(PaneTerminalModel.emulatorBytes(of: repaint, isFull: true)))

        #expect(screen.copied(hostText: nil) == "next\nls\n" + String(repeating: "b", count: 12))
    }

    @Test("往上捲的歷史:重播裡硬換行的折行列,有主機依據就併回")
    func replayHistoryUsesHostEvidence() {
        let screen = Screen(cols: 40, rows: 6)
        let id = "claude --resume 0123abcd-4567-89ef-0123-456789abcdef"
        // 主機的歷史是從逐列重畫的畫面收來的,折行處也是 `\r\n`。
        let bytes = Data((id.prefix(40) + "\r\n" + id.dropFirst(40) + "\r\n" + (1...20).map { "h\($0)" }.joined(separator: "\r\n")).utf8)
        screen.terminal.feedReplay(TerminalReplay(columns: 40, rows: 6, bytes: bytes))

        let text = screen.copied(hostText: id + "\nh1", from: Position(col: 0, row: 0), to: Position(col: 2, row: 2))

        #expect(text == id + "\nh1")
    }
}
