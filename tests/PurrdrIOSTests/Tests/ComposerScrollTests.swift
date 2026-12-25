#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 輸入框超過長高上限(8 行，#137)內捲後，捲動位置一律包含游標(#88 第 4 項)。以真正的 `ComposerTextEditor` 放進視窗驗證。
@Suite(.serialized)
@MainActor
struct ComposerScrollTests {
    /// 跟輸入列一樣的上下版面(#187):整寬輸入框在上、按鈕列在下。
    private struct Host: View {
        @State var text = ""
        @State var isFocused = true

        var body: some View {
            VStack(spacing: 0) {
                ComposerTextEditor(
                    text: $text, isFocused: $isFocused,
                    options: ComposerEditorOptions(
                        placeholder: "Message", canSend: true,
                        slashKey: { _ in false }, pasteAction: { .system }, onPasteImages: {}, onSend: {}
                    )
                )
                .frame(minHeight: 44)
                .padding(.horizontal, 4)
                HStack(spacing: 8) {
                    Color.clear.frame(width: 44, height: 44)
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 44, height: 44)
                }
            }
            .padding(.horizontal)
            .frame(width: 390)
        }
    }

    /// 超過 8 行上限的草稿(寬約 350pt 也超過 8 行)。
    private static let longDraft = String(repeating: "這是一段很長的文字用來把輸入框撐到四行以上", count: 12)

    @Test("逐字輸入超過上限：捲動位置包含游標")
    func typingBeyondLimitKeepsCaretVisible() async throws {
        let (window, textView) = try await mount()
        defer { window.isHidden = true }
        for character in Self.longDraft {
            textView.insertText(String(character))
            await Settling.nextFrame()
        }
        await settle(textView)

        #expect(textView.isScrollEnabled)
        expectCaretVisible(in: textView)
    }

    @Test("內捲後組字：捲動位置包含組字尾端的游標")
    func composingBeyondLimitKeepsCaretVisible() async throws {
        let (window, textView) = try await mount()
        defer { window.isHidden = true }
        for character in Self.longDraft {
            textView.insertText(String(character))
            await Settling.nextFrame()
        }
        await settle(textView)
        let composing = "再組一段字讓它換到下一行"
        textView.setMarkedText(composing, selectedRange: NSRange(location: (composing as NSString).length, length: 0))
        await settle(textView)

        #expect(textView.markedTextRange != nil, "組字狀態被清掉了")
        expectCaretVisible(in: textView)
    }

    @Test("貼上一大段文字：捲動位置停在貼上的結尾")
    func pastingLongTextKeepsCaretVisible() async throws {
        let (window, textView) = try await mount()
        defer { window.isHidden = true }
        textView.insertText(Self.longDraft)
        await settle(textView)

        #expect(textView.isScrollEnabled)
        expectCaretVisible(in: textView)
    }

    @Test("刪字縮回上限以內：關掉內捲並顯示全部文字")
    func deletingBackWithinLimitShowsAllText() async throws {
        let (window, textView) = try await mount()
        defer { window.isHidden = true }
        textView.insertText(Self.longDraft)
        await settle(textView)
        while (textView.text as NSString).length > 20 {
            textView.deleteBackward()
            await Settling.nextFrame()
        }
        await settle(textView)

        #expect(!textView.isScrollEnabled)
        #expect(textView.contentOffset.y <= 0.5, "縮回後仍捲在 \(textView.contentOffset.y)")
        expectCaretVisible(in: textView)
    }

    // MARK: - 輔助

    private func mount() async throws -> (UIWindow, KeyHandlingTextView) {
        // package 測試沒有 app 宿主、也沒有 window scene;`UIWindow(frame:)` 已 deprecated,經 UIView 的 metatype 建立。
        let windowType: UIView.Type = UIWindow.self
        let window = try #require(windowType.init(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) as? UIWindow)
        window.rootViewController = UIHostingController(rootView: Host())
        window.makeKeyAndVisible()
        await Settling.wait(window: window) { [Self.find(in: window)?.frame.debugDescription ?? ""] }
        let textView = try #require(Self.find(in: window))
        #expect(textView.becomeFirstResponder())
        await settle(textView)
        return (window, textView)
    }

    private static func find(in view: UIView) -> KeyHandlingTextView? {
        if let match = view as? KeyHandlingTextView { return match }
        for child in view.subviews {
            if let match = find(in: child) { return match }
        }
        return nil
    }

    /// 游標(組字中是組字尾端)整個落在可見範圍內。
    private func expectCaretVisible(in textView: UITextView, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let caretPosition = textView.selectedTextRange?.end else {
            Issue.record("沒有游標", sourceLocation: sourceLocation)
            return
        }
        let caret = textView.caretRect(for: caretPosition)
        let visibleTop = textView.contentOffset.y
        let visibleBottom = visibleTop + textView.bounds.height
        #expect(caret.minY >= visibleTop - 0.5 && caret.maxY <= visibleBottom + 0.5,
                "游標 \(caret.minY)…\(caret.maxY) 不在可見範圍 \(visibleTop)…\(visibleBottom)(內容高 \(textView.contentSize.height))",
                sourceLocation: sourceLocation)
    }

    /// 等 SwiftUI 跑完 binding 更新、`updateUIView`、`sizeThatFits` 與排到主執行緒的工作:版面停穩為止。
    private func settle(_ textView: UITextView) async {
        guard let window = textView.window else { return }
        await Settling.wait(window: window) {
            [textView.bounds.debugDescription, textView.contentSize.debugDescription, textView.contentOffset.debugDescription,
             "\(textView.isScrollEnabled)", "\(textView.selectedRange)"]
        }
    }
}
#endif
