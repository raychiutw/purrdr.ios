import Foundation
import PurrdrCore
import Testing

/// Mermaid 程式碼區塊：哪些要畫、pele 的回覆對應到哪種結果(#771)。
@Suite("Mermaid 繪製判斷")
struct MermaidRenderTests {
    static let flowchartSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 40" width="120" height="40" fill="var(--pele-fg,#1f1f1f)">\
    <rect x="0" y="0" width="120" height="40"/></svg>
    """

    // MARK: - 輸入

    @Test("語言標記是 mermaid(不分大小寫、前後空白)才畫成圖")
    func detectsMermaidLanguage() {
        #expect(MermaidRender.isMermaid(language: "mermaid"))
        #expect(MermaidRender.isMermaid(language: " Mermaid "))
        #expect(!MermaidRender.isMermaid(language: nil))
        #expect(!MermaidRender.isMermaid(language: "swift"))
        #expect(!MermaidRender.isMermaid(language: "mermaid-js"))
    }

    @Test("空白內容與太長的內容不執行 pele,直接回原因")
    func prechecksSource() {
        #expect(MermaidRender.precheck("") == .empty)
        #expect(MermaidRender.precheck("  \n\t") == .empty)
        #expect(MermaidRender.precheck("flowchart LR\n A --> B") == nil)
        let huge = String(repeating: "a", count: MermaidRender.maxCharacters + 1)
        #expect(MermaidRender.precheck(huge) == .tooLarge(limit: MermaidRender.maxCharacters))
        let atLimit = String(repeating: "a", count: MermaidRender.maxCharacters)
        #expect(MermaidRender.precheck(atLimit) == nil)
    }

    // MARK: - pele 回覆

    @Test("包裝函式的 JSON:成功帶 svg,失敗帶 error 與 code")
    func decodesEngineReply() {
        #expect(MermaidEngineReply(json: #"{"svg":"<svg/>"}"#) == .rendered(svg: "<svg/>"))
        #expect(MermaidEngineReply(json: #"{"error":"Parse error on line 2","code":"syntax"}"#)
            == .rejected(code: "syntax", message: "Parse error on line 2"))
        #expect(MermaidEngineReply(json: #"{"error":"boom","code":null}"#) == .rejected(code: nil, message: "boom"))
    }

    @Test("讀不懂的回覆當成執行錯誤")
    func malformedReplyIsRejected() {
        guard case .rejected(nil, _) = MermaidEngineReply(json: "not json") else {
            Issue.record("應該是沒有 code 的錯誤")
            return
        }
        guard case .rejected(nil, _) = MermaidEngineReply(json: "{}") else {
            Issue.record("沒有 svg 也沒有 error 應該是錯誤")
            return
        }
    }

    @Test("pele 的樣式位元:1 粗體、2 斜體、4 等寬")
    func decodesMeasurerStyle() {
        #expect(MermaidTextStyle(rawValue: 5) == [.bold, .monospaced])
        #expect(MermaidTextStyle(rawValue: 2).contains(.italic))
    }

    // MARK: - 結果

    @Test("SVG 解析得了就自己畫")
    func renderedSVGBecomesDrawing() throws {
        guard case .drawing(let drawing) = MermaidRender.outcome(for: .rendered(svg: Self.flowchartSVG)) else {
            Issue.record("應該是自製繪製")
            return
        }
        #expect(drawing.size == MermaidSize(width: 120, height: 40))
        #expect(drawing.commands.count == 1)
    }

    @Test("含 foreignObject 改用 WebKit 快照，大小取 SVG 的寬高")
    func foreignObjectFallsBackToWebSnapshot() {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 208 64" width="208" height="64">\
        <foreignObject width="10" height="10"><div>x</div></foreignObject></svg>
        """
        #expect(MermaidRender.outcome(for: .rendered(svg: svg)) == .webSnapshot(svg: svg, size: MermaidSize(width: 208, height: 64)))
    }

    @Test("SVG 有不支援的內容就失敗並帶原因")
    func undrawableSVGFails() {
        let svg = #"<svg width="1" height="1"><image href="x.png"/></svg>"#
        #expect(MermaidRender.outcome(for: .rendered(svg: svg)) == .failed(.undrawable(.unsupportedElement("image"))))
    }

    @Test("pele 的錯誤種類對應到原因:語法與語意、不支援的圖、超過上限、其他")
    func mapsPeleErrors() {
        #expect(MermaidRender.outcome(for: .rejected(code: "syntax", message: "Parse error")) == .failed(.syntax("Parse error")))
        #expect(MermaidRender.outcome(for: .rejected(code: "semantic", message: "Unknown node")) == .failed(.syntax("Unknown node")))
        #expect(MermaidRender.outcome(for: .rejected(code: "unsupported-diagram", message: "No diagram type")) == .failed(.unsupportedDiagram))
        #expect(MermaidRender.outcome(for: .rejected(code: "limit", message: "Too many edges")) == .failed(.limitExceeded))
        #expect(MermaidRender.outcome(for: .rejected(code: nil, message: "TypeError")) == .failed(.engineError("TypeError")))
    }

    @Test("逾時與載入不了 pele 都算失敗")
    func timeoutAndUnavailableFail() {
        #expect(MermaidRender.outcome(for: .timedOut) == .failed(.timedOut))
        #expect(MermaidRender.outcome(for: .unavailable) == .failed(.engineUnavailable))
    }

    // MARK: - 快取

    @Test("快取存得到，超過上限先丟最早的")
    func cacheEvictsOldest() {
        let cache = MermaidOutcomeCache(limit: 2)
        cache.store(.failed(.empty), for: "a")
        cache.store(.failed(.timedOut), for: "b")
        #expect(cache.outcome(for: "a") == .failed(.empty))
        cache.store(.failed(.limitExceeded), for: "c")
        #expect(cache.outcome(for: "a") == nil)
        #expect(cache.outcome(for: "b") == .failed(.timedOut))
        #expect(cache.outcome(for: "c") == .failed(.limitExceeded))
    }

    @Test("同一段原始碼再存一次只更新結果，不多占位置")
    func cacheReplacesSameSource() {
        let cache = MermaidOutcomeCache(limit: 2)
        cache.store(.failed(.empty), for: "a")
        cache.store(.failed(.timedOut), for: "a")
        cache.store(.failed(.limitExceeded), for: "b")
        #expect(cache.outcome(for: "a") == .failed(.timedOut))
        #expect(cache.outcome(for: "b") == .failed(.limitExceeded))
    }

    // MARK: - WebKit 快照的色票

    @Test("色票轉成 CSS 變數，依名稱排序;半透明用 rgba")
    func paletteBecomesCSSVariables() {
        let palette = MermaidPalette(tokens: [
            "line": MermaidRGBA(hex: 0xE5E5EA),
            "bg": MermaidRGBA(hex: 0x000000),
            "muted": MermaidRGBA(red: 1, green: 0, blue: 0, alpha: 0.5),
        ])
        #expect(palette.cssVariables == "--pele-bg:#000000;--pele-line:#e5e5ea;--pele-muted:rgba(255,0,0,0.5);")
    }
}
