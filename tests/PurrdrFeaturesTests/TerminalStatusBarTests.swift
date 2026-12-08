import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 終端機的 Claude Code 狀態列(#931):從畫面認出輸入框下方的狀態列、產生一行摘要;展開狀態只在進入畫面時重置。
@Suite("終端機:狀態列收起")
struct TerminalStatusBarTests {
    @Test("認得輸入框下方的狀態列,原樣保留逐行內容")
    func recognizesStatusLines() throws {
        let bar = try #require(ClaudeStatusBar.parse(screen: PaneScreens.text("claude-statusline")))
        #expect(bar.lines == [
            "Opus 4.7 · weather-app · main",
            "5h 28% · 7d 12% · ctx 41% · $1.84",
            "⏵⏵ accept edits on (shift+tab to cycle)",
        ])
        #expect(!bar.hasWarning)
    }

    @Test("空格子(SwiftTerm 的 NUL)不影響辨識:分隔線折行後短的那半行、輸入列都帶 NUL 尾巴")
    func toleratesNullPaddedCells() throws {
        let pad = String(repeating: "\u{0}", count: 20)
        let rule = String(repeating: "─", count: 49)
        let screen = [
            "demo@purrdr ledger % statusbar" + pad,
            rule, "───────────" + pad, "❯" + pad, rule, "───────────" + pad,
            "  Opus 4.7 · ledger · main" + pad, "  5h 28% · 7d 12% · ctx 41% · $1.84" + pad,
        ].joined(separator: "\n")
        let bar = try #require(ClaudeStatusBar.parse(screen: screen))
        #expect(bar.summary == "5h 28% · 7d 12% · ctx 41%")
        #expect(bar.lines.allSatisfy { !$0.contains("\u{0}") })
    }

    @Test("摘要是一行,只挑用量與 Context")
    func summaryKeepsUsageAndContext() throws {
        let bar = try #require(ClaudeStatusBar.parse(screen: PaneScreens.text("claude-statusline")))
        #expect(bar.summary == "5h 28% · 7d 12% · ctx 41%")
        #expect(!bar.summary.contains("\n"))
    }

    @Test("狀態列有警告:hasWarning 為真,警告行仍在內容裡")
    func detectsWarning() throws {
        let bar = try #require(ClaudeStatusBar.parse(screen: PaneScreens.text("claude-statusline-warning")))
        #expect(bar.hasWarning)
        #expect(bar.lines.contains("⚠ Context almost full · run /compact"))
        #expect(bar.summary == "5h 92% · 7d 61% · ctx 88%")
    }

    @Test("沒有自訂狀態列(只有 Claude 內建的「? for shortcuts」)不產生摘要")
    func shortcutsHintIsNotAStatusLine() {
        #expect(ClaudeStatusBar.parse(screen: PaneScreens.text("claude-idle")) == nil)
    }

    @Test("不是 Claude Code 的畫面(Codex、Antigravity、一般 shell)認不出")
    func otherAgentsHaveNoStatusBar() {
        #expect(ClaudeStatusBar.parse(screen: PaneScreens.text("codex-command")) == nil)
        #expect(ClaudeStatusBar.parse(screen: PaneScreens.text("agy-idle-default")) == nil)
        #expect(ClaudeStatusBar.parse(screen: "$ ls\nREADME.md\n$ ") == nil)
        #expect(ClaudeStatusBar.parse(screen: "") == nil)
    }

    @Test("權限提示等對話框畫面不是狀態列")
    func dialogIsNotStatusBar() {
        #expect(ClaudeStatusBar.parse(screen: PaneScreens.text("claude-bash")) == nil)
    }

    @Test("摘要沒有用量或 Context 時退回第一行")
    func summaryFallsBackToFirstLine() throws {
        let rule = String(repeating: "─", count: 40)
        let screen = "hi\n\(rule)\n❯\n\(rule)\n  Opus 4.7 · weather-app\n"
        #expect(try #require(ClaudeStatusBar.parse(screen: screen)).summary == "Opus 4.7 · weather-app")
    }

    // MARK: - model

    @MainActor
    @Test("進入畫面時收起;點摘要展開、再點收起")
    func expandAndCollapse() {
        let model = PaneTerminalModelTests.makeModel(FakeHostConnection())
        #expect(model.statusBar == nil)
        model.setScreenText(PaneScreens.text("claude-statusline"))
        #expect(model.statusBar?.summary == "5h 28% · 7d 12% · ctx 41%")
        #expect(!model.isStatusBarExpanded)
        model.toggleStatusBar()
        #expect(model.isStatusBarExpanded)
        model.toggleStatusBar()
        #expect(!model.isStatusBarExpanded)
    }

    @MainActor
    @Test("離開畫面(hangUp)再回來,狀態列是收起的")
    func leavingCollapses() {
        let model = PaneTerminalModelTests.makeModel(FakeHostConnection())
        model.setScreenText(PaneScreens.text("claude-statusline"))
        model.toggleStatusBar()
        model.hangUp()
        #expect(!model.isStatusBarExpanded)
    }

    @MainActor
    @Test("畫面上認不出狀態列(離開 Claude Code)就沒有摘要,也收起")
    func losingStatusBarCollapses() {
        let model = PaneTerminalModelTests.makeModel(FakeHostConnection())
        model.setScreenText(PaneScreens.text("claude-statusline"))
        model.toggleStatusBar()
        model.setScreenText("$ ")
        #expect(model.statusBar == nil)
        #expect(!model.isStatusBarExpanded)
    }

    @MainActor
    @Test("收起時新出現警告,摘要標警告;沒有警告就不標")
    func warningAppearsWhileCollapsed() {
        let model = PaneTerminalModelTests.makeModel(FakeHostConnection())
        model.setScreenText(PaneScreens.text("claude-statusline"))
        #expect(model.statusBar?.hasWarning == false)
        model.setScreenText(PaneScreens.text("claude-statusline-warning"))
        #expect(model.statusBar?.hasWarning == true)
    }
}
