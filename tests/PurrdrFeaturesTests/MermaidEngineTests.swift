#if canImport(JavaScriptCore)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// pele 在 JavaScriptCore 的執行(#771);JavaScriptCore 只在 Apple 平台，由 CI 的 macOS 跑。
@Suite("Mermaid 執行")
struct MermaidEngineTests {
    static func drawing(_ outcome: MermaidRenderOutcome) -> MermaidDrawing? {
        if case .drawing(let drawing) = outcome { return drawing }
        return nil
    }

    @Test("流程圖畫成自製繪製指令，含節點文字")
    func rendersFlowchart() async throws {
        let engine = MermaidEngine()
        let outcome = await engine.render("flowchart LR\n  A[手機] --> B(主機)")
        let drawing = try #require(Self.drawing(outcome), "結果:\(outcome)")
        #expect(drawing.size.width > 0)
        #expect(drawing.size.height > 0)
        let texts = drawing.commands.compactMap { command -> String? in
            guard case .text(let text) = command else { return nil }
            return text.lines.flatMap(\.spans).map(\.text).joined()
        }
        #expect(texts.contains("手機"))
        #expect(texts.contains("主機"))
    }

    @Test("語法錯誤回 pele 的說明")
    func syntaxErrorKeepsPeleMessage() async {
        let outcome = await MermaidEngine().render("flowchart LR\n  A --> ")
        guard case .failed(.syntax(let message)) = outcome else {
            Issue.record("應該是語法錯誤:\(outcome)")
            return
        }
        #expect(message.contains("line 2"))
    }

    @Test("認不得的圖表種類回不支援")
    func unknownDiagramIsUnsupported() async {
        #expect(await MermaidEngine().render("notadiagram\n  x") == .failed(.unsupportedDiagram))
    }

    @Test("空白內容不執行就失敗")
    func emptySourceFails() async {
        #expect(await MermaidEngine().render("   ") == .failed(.empty))
    }

    @Test("字寬用 Core Text 量：標籤越長，圖越寬")
    func measuresLabelsWithCoreText() async throws {
        let engine = MermaidEngine()
        let short = try #require(Self.drawing(await engine.render("flowchart LR\n  A[短]")))
        let long = try #require(Self.drawing(await engine.render("flowchart LR\n  A[很長很長很長很長很長的標籤]")))
        #expect(long.size.width > short.size.width + 50)
    }

    @Test("畫過的結果之後可以同步取得")
    func cachesOutcome() async {
        let engine = MermaidEngine()
        let source = "flowchart LR\n  A --> B"
        #expect(engine.cachedOutcome(for: source) == nil)
        let outcome = await engine.render(source)
        #expect(engine.cachedOutcome(for: source) == outcome)
    }

    /// `slow` 忙 2 秒，其他立刻回一張 1×1 的圖。
    static let slowScript = """
    var pele = { render: function (source) {
      if (source === 'slow') { var end = Date.now() + 2000; while (Date.now() < end) {} }
      return { svg: '<svg width="1" height="1"></svg>', width: 1, height: 1 };
    } };
    """

    @Test("逾時算失敗;之後的圖換新的執行環境，不被卡住")
    func timesOutAndRecovers() async {
        let engine = MermaidEngine(script: Self.slowScript, timeout: .milliseconds(200))
        #expect(await engine.render("slow") == .failed(.timedOut))
        guard case .drawing = await engine.render("fast") else {
            Issue.record("逾時後的下一張應該畫得出來")
            return
        }
    }

    @Test("不是 pele 的例外當成執行錯誤")
    func scriptExceptionIsEngineError() async {
        let engine = MermaidEngine(script: "var pele = { render: function () { throw new TypeError('boom'); } };")
        #expect(await engine.render("flowchart LR\n  A") == .failed(.engineError("boom")))
    }
}
#endif
