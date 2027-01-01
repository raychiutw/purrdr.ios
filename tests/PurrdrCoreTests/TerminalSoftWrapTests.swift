import PurrdrCore
import Testing

/// 哪些列是自動折行(#1745):模擬器記得,或主機的不折行文字證實;都沒有就保留換行。
@Suite("終端機拷貝:自動折行的規則")
struct TerminalSoftWrapTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let rows: [TerminalSoftWrap.Row]
        let host: String
        let expected: String
    }

    static func rows(_ texts: String...) -> [TerminalSoftWrap.Row] { texts.map { TerminalSoftWrap.Row(text: $0) } }

    /// 欄寬 8。
    static let cases: [Case] = [
        Case(testDescription: "主機說是一行", rows: rows("abcdefgh", "ij      "), host: "abcdefghij", expected: "abcdefghij"),
        Case(testDescription: "剛好滿欄的真換行", rows: rows("abcdefgh", "ij      "), host: "abcdefgh\nij", expected: "abcdefgh\nij"),
        Case(testDescription: "沒填滿的列", rows: rows("abc     ", "def     "), host: "abcdef\nabc\ndef", expected: "abc\ndef"),
        Case(testDescription: "折在空白", rows: rows("abcdefg ", "h       "), host: "abcdefg h", expected: "abcdefg h"),
        Case(testDescription: "折三列", rows: rows("abcdefgh", "ijklmnop", "q       "), host: "abcdefghijklmnopq", expected: "abcdefghijklmnopq"),
        Case(testDescription: "同樣兩列在主機既折行又各自成行:分不出來就保留換行",
             rows: rows("────────", "────────"), host: "────────────────\n────────\n────────", expected: "────────\n────────"),
        Case(testDescription: "全形字放不下最後一欄,空出的那格不是內容",
             rows: [.init(text: "abcdefg "), .init(text: "中      ", startsWide: true)], host: "abcdefg中", expected: "abcdefg中"),
        Case(testDescription: "模擬器記得折行,不必問主機",
             rows: [.init(text: "abcdefgh"), .init(text: "ij\u{0}\u{0}", isWrapped: true)], host: "", expected: "abcdefghij"),
        Case(testDescription: "行尾補滿的空白與結尾空列不帶走", rows: rows("ls      ", "        ", "pwd     ", "        "), host: "ls\n\npwd", expected: "ls\n\npwd"),
        Case(testDescription: "只選到中間:換行判斷看整列,文字取選到的部分",
             rows: [.init(text: "abcdefgh", selected: "gh"), .init(text: "ij      ", selected: "i")], host: "abcdefghij", expected: "ghi"),
    ]

    @Test("自動折行的判斷", arguments: cases)
    func joins(_ example: Case) {
        #expect(TerminalSoftWrap.text(example.rows, hostText: example.host) == example.expected)
    }
}
