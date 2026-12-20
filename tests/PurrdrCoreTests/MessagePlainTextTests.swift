import Foundation
import PurrdrCore
import Testing

/// 訊息的純文字(#1523):「複製」與「分享」共用,只留畫面上看得到的字。
@Suite("訊息純文字")
struct MessagePlainTextTests {
    @Test(
        "各種區塊轉成純文字",
        arguments: [
            ("段落", "Hello **world** and *you*", "Hello world and you"),
            ("標題", "## Title\n\nbody", "Title\n\nbody"),
            ("無序清單", "- one\n- **two**", "• one\n• two"),
            ("有序清單", "3. a\n4. b", "3. a\n4. b"),
            ("行內程式碼", "run `swift test` now", "run swift test now"),
            ("程式碼區塊只留內容", "before\n\n```swift\nlet x = 1\nprint(x)\n```\n\nafter", "before\n\nlet x = 1\nprint(x)\n\nafter"),
            ("表格每列一行、Tab 分隔", "| a | b |\n|---|---|\n| 1 | **2** |\n| 3 | 4 |", "a\tb\n1\t2\n3\t4"),
            ("行內數學式放原始碼", "area is $\\pi r^2$ ok", "area is $\\pi r^2$ ok"),
            ("區塊數學式放原始碼", "$$\nx^2\n$$", "$$x^2$$"),
            ("Mermaid 放原始碼", "```mermaid\ngraph TD\nA-->B\n```", "graph TD\nA-->B"),
            ("連結留顯示文字", "see [docs](https://example.com/a) here", "see docs here"),
            ("圖片不輸出", "![shot](https://example.com/a.png)", ""),
            ("引用留內容", "> quoted **text**", "quoted text"),
            ("水平線不輸出", "a\n\n---\n\nb", "a\n\nb"),
            ("混合", "# T\n\ntext with [l](https://e.com)\n\n- x\n\n```\ncode\n```\n\n| h |\n|---|\n| v |", "T\n\ntext with l\n\n• x\n\ncode\n\nh\nv"),
        ])
    func conversions(_ name: String, _ markdown: String, _ expected: String) {
        #expect(MessagePlainText.make(markdown: markdown) == expected, Comment(rawValue: name))
    }

    @Test("使用者訊息:只有使用者打的字,原樣不動(Markdown 符號保留、不含上傳路徑與圖片)")
    func userMessageIsTheTypedTextVerbatim() {
        let bubble = UserBubble(
            id: "u1", text: "**keep** `these` /deploy now", date: nil, imageCount: 1,
            imagePaths: ["/tmp/purrdr-uploads/a.png"], filePaths: ["/tmp/purrdr-uploads/b.pdf"])
        #expect(MessagePlainText.make(user: bubble) == "**keep** `these` /deploy now")
    }

    @Test("使用者訊息只有圖片:純文字是空的,選單沒有任何項目")
    func imageOnlyUserMessageHasNoMenu() {
        let bubble = UserBubble(id: "u2", text: "", date: nil, imageCount: 2, imagePaths: ["/tmp/x.png"])
        let plain = MessagePlainText.make(user: bubble)
        #expect(plain.isEmpty)
        #expect(ChatListMenuPlan.messageItems(plainText: plain, canReply: true).isEmpty)
    }
}
