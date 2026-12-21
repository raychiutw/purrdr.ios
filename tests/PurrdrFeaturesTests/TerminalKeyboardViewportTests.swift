import PurrdrAgentFeatures
import Testing

/// 鍵盤升降不改終端機的欄列數(#357):容器因鍵盤變矮時,終端機視圖維持原高度、只上移到游標可見。
@Suite("鍵盤升降不觸發 resize")
struct TerminalKeyboardViewportTests {
    typealias Size = TerminalKeyboardViewport.Size
    let portrait = Size(width: 400, height: 600)
    let withKeyboard = Size(width: 400, height: 300)

    @Test("沒有鍵盤:終端機高度就是容器高度")
    func followsContainerWithoutKeyboard() {
        var viewport = TerminalKeyboardViewport()
        #expect(viewport.terminalHeight(container: portrait, keyboardVisible: false) == 600)
        #expect(viewport.terminalHeight(container: Size(width: 400, height: 500), keyboardVisible: false) == 500)
    }

    @Test("鍵盤升起使容器變矮:終端機維持原高度(列數不變)")
    func keepsHeightWhenKeyboardShrinksContainer() {
        var viewport = TerminalKeyboardViewport()
        _ = viewport.terminalHeight(container: portrait, keyboardVisible: false)

        #expect(viewport.terminalHeight(container: withKeyboard, keyboardVisible: true) == 600)
        // 鍵盤期間重複排版也一樣
        #expect(viewport.terminalHeight(container: withKeyboard, keyboardVisible: true) == 600)
    }

    @Test("鍵盤收起:回到容器高度,與升起前相同")
    func restoresWhenKeyboardHides() {
        var viewport = TerminalKeyboardViewport()
        _ = viewport.terminalHeight(container: portrait, keyboardVisible: false)
        _ = viewport.terminalHeight(container: withKeyboard, keyboardVisible: true)

        #expect(viewport.terminalHeight(container: portrait, keyboardVisible: false) == 600)
    }

    @Test("鍵盤期間旋轉(寬度變了):重新以新的容器大小為準,旋轉本來就要 resize")
    func rotationWithKeyboardResizes() {
        var viewport = TerminalKeyboardViewport()
        _ = viewport.terminalHeight(container: portrait, keyboardVisible: false)
        _ = viewport.terminalHeight(container: withKeyboard, keyboardVisible: true)

        #expect(viewport.terminalHeight(container: Size(width: 800, height: 150), keyboardVisible: true) == 150)
        // 之後鍵盤收起:容器變高,照容器
        #expect(viewport.terminalHeight(container: Size(width: 800, height: 350), keyboardVisible: false) == 350)
    }

    @Test("實體鍵盤(鍵盤狀態升起但容器沒變矮):照容器高度")
    func hardwareKeyboardDoesNotPin() {
        var viewport = TerminalKeyboardViewport()
        _ = viewport.terminalHeight(container: portrait, keyboardVisible: false)

        #expect(viewport.terminalHeight(container: portrait, keyboardVisible: true) == 600)
    }

    @Test("游標在可見區域內不位移;被鍵盤擋住就上移到剛好看到,最多移到底")
    func caretOffset() {
        // 可見 300、終端機 600
        #expect(TerminalKeyboardViewport.offset(caretBottom: 200, visibleHeight: 300, terminalHeight: 600) == 0)
        #expect(TerminalKeyboardViewport.offset(caretBottom: 450, visibleHeight: 300, terminalHeight: 600) == -150)
        #expect(TerminalKeyboardViewport.offset(caretBottom: 900, visibleHeight: 300, terminalHeight: 600) == -300)
        // 沒有鍵盤(終端機不比可見區域高):不位移
        #expect(TerminalKeyboardViewport.offset(caretBottom: 450, visibleHeight: 600, terminalHeight: 600) == 0)
    }

    @Test("上移量取整到列高的倍數(向上),頂列不被切半;游標列仍完整可見(#471)")
    func offsetRoundsUpToWholeRows() {
        let row = 20.0
        // 游標底 450、可見 300 → 原需上移 150(不是 20 的倍數)→ 取整為 160
        #expect(TerminalKeyboardViewport.offset(
            caretBottom: 450, visibleHeight: 300, terminalHeight: 600, rowHeight: row) == -160)
        // 已是倍數:不變
        #expect(TerminalKeyboardViewport.offset(
            caretBottom: 460, visibleHeight: 300, terminalHeight: 600, rowHeight: row) == -160)
        // 取整後不超過終端機底(最多移到底)
        #expect(TerminalKeyboardViewport.offset(
            caretBottom: 599, visibleHeight: 300, terminalHeight: 600, rowHeight: row) == -300)
        // 游標在可見區域內:不位移
        #expect(TerminalKeyboardViewport.offset(
            caretBottom: 200, visibleHeight: 300, terminalHeight: 600, rowHeight: row) == 0)
        // 各種鍵盤高度與列高:位移為列高整數倍(或到底),且游標底緣仍在可見區域內
        for rowHeight in [14.5, 17.0, 20.0, 23.3] {
            for visible in stride(from: 150.0, through: 450.0, by: 7.0) {
                for caret in stride(from: 10.0, through: 600.0, by: 13.0) {
                    let o = TerminalKeyboardViewport.offset(
                        caretBottom: caret, visibleHeight: visible, terminalHeight: 600, rowHeight: rowHeight)
                    let rows = -o / rowHeight
                    let whole = abs(rows - rows.rounded()) < 1e-9
                    #expect(o == 0 || whole || o == -(600 - visible))
                    #expect(caret + o <= visible + 1e-9 || o == -(600 - visible))
                }
            }
        }
    }

    @Test("按鍵列蓋在底部(#921):不進容器高度,格數不變;游標被它蓋住時上移到可見")
    func keyBarOverlayKeepsHeightAndRevealsCaret() {
        // 沒有 keyboardWillShow(iPad 外接鍵盤)時按鍵列照樣出現:容器高度沒變,終端機高度就不變。
        var viewport = TerminalKeyboardViewport()
        let height = viewport.terminalHeight(container: portrait, keyboardVisible: false)
        #expect(height == portrait.height)
        let visible = TerminalKeyboardViewport.visibleHeight(containerHeight: 600, obscuredBottom: 56)
        #expect(visible == 544)
        #expect(TerminalKeyboardViewport.visibleHeight(containerHeight: 40, obscuredBottom: 56) == 0)
        // 游標在最底一列(被 56pt 的按鍵列蓋住):上移 16pt 才完整可見,上限是蓋住的高度。
        let offset = TerminalKeyboardViewport.offset(caretBottom: 560, visibleHeight: visible, terminalHeight: 600)
        #expect(offset == -16)
        #expect(TerminalKeyboardViewport.offset(caretBottom: 560, visibleHeight: 600, terminalHeight: 600) == 0)
    }
}

/// 隱藏 CLI 狀態列時的位置(#1378):最底那幾列移到容器底下裁掉(整個視圖下移),
/// 輸入框貼在按鍵列上方;游標一定在可見區域內——鍵盤升起、游標以下的空間不夠時,少藏幾列。
@Suite("隱藏底部列的視圖位置")
struct TerminalHiddenBottomOffsetTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let caretBottom: Double
        let visible: Double
        let terminalHeight: Double
        var hidden = 0.0
        var rowHeight: Double?
        let expected: Double
        var testDescription: String { name }
    }

    // 容器 600、按鍵列 50(可見 550)、終端機 600,輸入框游標底在隱藏區之上。
    static let rows: [Row] = [
        Row(name: "沒隱藏:與原行為相同(游標在可見內不位移)", caretBottom: 200, visible: 550, terminalHeight: 600, expected: 0),
        Row(name: "隱藏 176、游標底 424:下移後上移到輸入框貼在按鍵列上方", caretBottom: 424, visible: 550, terminalHeight: 600, hidden: 176, expected: 126),
        Row(name: "隱藏 176、游標很高(100):不必上移,整個視圖下移 176(guard:needed ≤ 0)", caretBottom: 100, visible: 550, terminalHeight: 600, hidden: 176, expected: 176),
        Row(name: "沒有被擋住(終端機不高於可見區):只下移隱藏高度(guard:終端機 ≤ 可見)", caretBottom: 400, visible: 600, terminalHeight: 600, hidden: 100, expected: 100),
        Row(name: "鍵盤升起(可見 250)、游標底 420:上移到游標可見", caretBottom: 420, visible: 250, terminalHeight: 600, hidden: 176, expected: -170),
        Row(name: "鍵盤升起、游標以下只剩 10:少藏到 10,游標仍在可見區內", caretBottom: 590, visible: 250, terminalHeight: 600, hidden: 176, expected: -340),
        Row(name: "游標超出終端機底(防禦):不藏,只上移到可移動範圍", caretBottom: 650, visible: 550, terminalHeight: 600, hidden: 176, expected: -50),
        Row(name: "帶列高:上移量 36 取整到列高倍數 48,仍在可移動範圍內", caretBottom: 410, visible: 550, terminalHeight: 600, hidden: 176, rowHeight: 16, expected: 128),
    ]

    @Test("位移依隱藏高度、游標與可見區域決定", arguments: rows)
    func offset(_ row: Row) {
        #expect(
            TerminalKeyboardViewport.offset(
                caretBottom: row.caretBottom, visibleHeight: row.visible, terminalHeight: row.terminalHeight,
                rowHeight: row.rowHeight, hiddenBottom: row.hidden) == row.expected)
    }

    @Test("不變式:游標只要放得進可見區域,位移後一定在可見區域內", arguments: rows)
    func caretStaysVisible(_ row: Row) {
        // 防禦案例(游標本來就在終端機之外)不在不變式內。
        guard row.caretBottom <= row.terminalHeight else { return }
        let y = TerminalKeyboardViewport.offset(
            caretBottom: row.caretBottom, visibleHeight: row.visible, terminalHeight: row.terminalHeight,
            rowHeight: row.rowHeight, hiddenBottom: row.hidden)
        #expect(row.caretBottom + y <= row.visible)
    }
}
