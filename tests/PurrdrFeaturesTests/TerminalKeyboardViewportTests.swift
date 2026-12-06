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

    @Test("鍵盤鈕只擋右下一塊(#921):游標在鈕左邊不必為它上移,在它上方才上移")
    func keyboardButtonOnlyObscuresItsOwnColumns() {
        // 容器 400 寬、鈕擋右側 68pt、高 68pt。
        func visible(caretMaxX: Double) -> Double {
            TerminalKeyboardViewport.visibleHeight(
                containerHeight: 600, obscuredBottom: 68, obscuredTrailingWidth: 68, containerWidth: 400, caretMaxX: caretMaxX)
        }
        #expect(visible(caretMaxX: 100) == 600)
        #expect(visible(caretMaxX: 332) == 600)
        #expect(visible(caretMaxX: 333) == 532)
        #expect(visible(caretMaxX: 400) == 532)
        // 沒有 trailing 寬度(按鍵列)整列都擋,不看游標的橫向位置。
        #expect(TerminalKeyboardViewport.visibleHeight(containerHeight: 600, obscuredBottom: 56, containerWidth: 400, caretMaxX: 10) == 544)
    }
}
