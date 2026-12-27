#if os(iOS)
import PurrdrDesign
import Testing
import UIKit
@testable import PurrdrFeatures

/// 輸入框的 slash 指令著色(#469):開頭一律、文中只認已知名稱,組字中不動屬性,接著打的字是一般色。
@Suite(.serialized)
@MainActor
struct ComposerSlashHighlightTests {
    private func makeView(_ text: String, known: Set<String>) -> KeyHandlingTextView {
        let view = KeyHandlingTextView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        view.inlineSlashNames = known
        view.text = text
        view.highlightSlashToken()
        return view
    }

    /// 以 `.label` 以外的顏色顯示的子字串。
    private func coloredRanges(in view: KeyHandlingTextView) -> [String] {
        var result: [String] = []
        let storage = view.textStorage
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let color = value as? UIColor, color != .label {
                result.append((storage.string as NSString).substring(with: range))
            }
        }
        return result
    }

    @Test("開頭與文中已知指令都上色，/tmp 與未知名稱不上色")
    func inlineKnownOnly() {
        let view = makeView("/tdd 看 /grill 與 /tmp 與 /nope", known: ["/grill"])
        #expect(coloredRanges(in: view) == ["/tdd", "/grill"])
    }

    @Test("已知名稱集合改變後重畫")
    func knownNamesChange() {
        let view = makeView("先 /grill", known: [])
        #expect(coloredRanges(in: view) == [])
        view.inlineSlashNames = ["/grill"]
        #expect(coloredRanges(in: view) == ["/grill"])
    }

    @Test("選用後接著打的字是一般色，指令顏色不延續")
    func typingAfterTokenIsPlain() {
        let view = makeView("先 /grill", known: ["/grill"])
        view.selectedRange = NSRange(location: (view.text as NSString).length, length: 0)
        view.insertText(" ok")
        view.highlightSlashToken()
        #expect(coloredRanges(in: view) == ["/grill"])
        #expect(view.typingAttributes[.foregroundColor] as? UIColor == .label)
    }

    @Test("送出指令、輸入框清空後,接著組字與打的字都是一般色", arguments: ["/tdd", "/tdd 看看"])
    func textAfterClearingCommandIsPlain(sent: String) {
        let view = makeView(sent, known: [])
        view.selectedRange = NSRange(location: (view.text as NSString).length, length: 0)
        view.replaceText(with: "")
        #expect(view.typingAttributes[.foregroundColor] as? UIColor == .label)
        view.setMarkedText("那還是", selectedRange: NSRange(location: 3, length: 0))
        view.contentDidChange()
        #expect(coloredRanges(in: view) == [])
        view.unmarkText()
        view.contentDidChange()
        view.insertText("依序問完")
        view.contentDidChange()
        #expect(coloredRanges(in: view) == [])
    }

    @Test("使用者自己把指令刪光再打字:也是一般色")
    func textAfterDeletingCommandIsPlain() {
        let view = makeView("/tdd", known: [])
        view.selectedRange = NSRange(location: 4, length: 0)
        for _ in 0..<4 { view.deleteBackward(); view.contentDidChange() }
        view.setMarkedText("那", selectedRange: NSRange(location: 1, length: 0))
        view.contentDidChange()
        #expect(coloredRanges(in: view) == [])
    }

    @Test("不是指令的字帶著別種顏色(輸入法留下的綠色):改回一般色", arguments: ["先 /grill 再說", "完全沒有指令"])
    func foreignColorIsReset(text: String) {
        let view = makeView(text, known: ["/grill"])
        let length = (text as NSString).length
        view.textStorage.addAttribute(.foregroundColor, value: PaletteColor.accentText.uiColor, range: NSRange(location: length - 2, length: 2))
        view.contentDidChange()
        #expect(coloredRanges(in: view) == (text.contains("/grill") ? ["/grill"] : []))
    }

    @Test("組字中不動屬性")
    func composingLeavesAttributes() {
        let view = makeView("先 ", known: ["/grill"])
        view.selectedRange = NSRange(location: 2, length: 0)
        view.setMarkedText("/grill", selectedRange: NSRange(location: 6, length: 0))
        view.highlightSlashToken()
        #expect(coloredRanges(in: view) == [], "組字中改屬性會打斷輸入法")
        view.unmarkText()
        view.highlightSlashToken()
        #expect(coloredRanges(in: view) == ["/grill"])
    }
}
#endif
