import Foundation
import PurrdrCore
@testable import PurrdrDemo
import Testing

/// 審查備註的「show preview」一步(#785、spec #752 故事 66):Demo 的回覆展示新的聊天顯示。
@Suite("Demo 主機的聊天顯示範例")
struct DemoRichContentTests {
    private func blocks(of prompt: String) -> [MarkdownBlock] {
        let reply = DemoTranscripts.reply(to: prompt, number: 1, at: Date(timeIntervalSince1970: 0))
        return reply.filter { $0.role == .assistant }
            .flatMap(\.parts)
            .compactMap { if case .text(let text) = $0 { text } else { nil } }
            .flatMap { Markdown.parse($0) }
    }

    private func codeBlocks(of prompt: String) -> [(language: String, code: String)] {
        blocks(of: prompt).compactMap {
            if case .code(let language, let text) = $0 { (language ?? "", text) } else { nil }
        }
    }

    @Test("「show preview」的回覆有表格、上色程式碼、數學式、Mermaid 與可預覽的 HTML")
    func replyShowsRichContent() {
        let all = blocks(of: "Show preview")
        let code = codeBlocks(of: "Show preview")
        #expect(all.contains { if case .table = $0 { true } else { false } })
        #expect(all.contains { if case .paragraph(let inlines) = $0 { inlines.contains { if case .math = $0 { true } else { false } } } else { false } })
        #expect(code.contains { $0.language == "swift" })
        #expect(code.contains { $0.language == "mermaid" })
        #expect(code.contains { HTMLPreviewEligibility.canPreview(language: $0.language, code: $0.code) })
    }

    @Test("Demo 不連網路:HTML 範例不引用任何網址")
    func htmlSampleIsSelfContained() {
        let html = codeBlocks(of: "show preview").filter { $0.language == "html" }.map(\.code).joined()
        #expect(!html.isEmpty)
        #expect(!html.contains("://") && !html.contains("src=") && !html.contains("@import"))
    }

    @Test("其他訊息照舊回固定的說明")
    func otherPromptsKeepTheFixedReply() {
        #expect(codeBlocks(of: "Add a header row too?").isEmpty)
    }

    @Test("HTML 範例的品牌色用注入的值;注入品牌色時與改動前逐字相同")
    func previewColorsAreInjected() {
        let injected = DemoTranscripts.previewReply(DemoPreviewColors(light: "#6DB19A", dark: "#6DB19A"))
        #expect(injected.contains("<style>body { font: 17px -apple-system; padding: 16px } b { color: #6DB19A } @media (prefers-color-scheme: dark) { b { color: #6DB19A } }</style>"))
        #expect(!DemoTranscripts.previewReply(nil).contains("color:"))
    }

    @Test("DemoHost 把注入的顏色帶到「show preview」的回覆")
    func replyCarriesInjectedColors() {
        let reply = DemoTranscripts.reply(
            to: "show preview", number: 1, at: Date(timeIntervalSince1970: 0),
            previewColors: DemoPreviewColors(light: "#112233", dark: "#445566"))
        #expect(reply.flatMap(\.parts).contains { if case .text(let text) = $0 { text.contains("#112233") && text.contains("#445566") } else { false } })
    }
}
