import PurrdrCore
import PurrdrTestSupport
import Testing

/// Agent 設定檔的畫面組(#441、ADR-0013):面板、檔案選擇器、權限模式、選模型的驗證開關,與 ACP 詞彙的輸出。
/// 解析一律以錄製的畫面(`Fixtures/screens/`)驅動。
@Suite("Agent 設定檔的畫面組")
struct ScreenDialectTests {
    private static func dialect(_ herdrName: String) -> ScreenDialect {
        AgentCatalog.profile(forHerdrName: herdrName).screen
    }

    private static func unverified(panel: ScreenDialect.PanelStyle? = nil) -> ScreenDialect {
        ScreenDialect(name: "test", verification: .unverified(documentedFor: "test"), panel: panel)
    }

    // MARK: - 設定檔目錄

    @Test("Claude 與 Codex 有面板格式;其他種類用通用畫面組(什麼都不讀、不操作)")
    func catalogAssignment() {
        #expect(Self.dialect("claude").panel == .claude)
        #expect(Self.dialect("codex").panel == .codex)
        for name in ["grok", "pi", "gemini", "unknown-agent"] {
            #expect(Self.dialect(name) == .generic, "\(name)")
        }
        #expect(!ScreenDialect.generic.readsPanels)
    }

    @Test("能力:建議只有 Claude;檔案選擇器只有 Codex;模型、effort、權限模式不在畫面組裡(主機回報,ADR-0037)")
    func capabilities() {
        let claude = Self.dialect("claude"), codex = Self.dialect("codex")
        #expect(claude.readsPromptSuggestions && !codex.readsPromptSuggestions)
        #expect(codex.detectsFilePicker && codex.transcriptStartsAfterFirstMessage)
        #expect(!claude.detectsFilePicker && !claude.transcriptStartsAfterFirstMessage)
    }

    @Test("Antigravity 沒有面板格式:不讀面板")
    func antigravityHasNoPanel() {
        let agy = Self.dialect("agy")
        #expect(agy.isVerified && !agy.readsPanels)
    }

    @Test("herdr 的別名(claude-code)也取到同一份畫面組")
    func aliasResolves() {
        #expect(Self.dialect("claude-code") == Self.dialect("claude"))
    }

    // MARK: - 驗證開關

    @Test("沒驗證過的方言:面板不開放")
    func unverifiedDialectOpensNothing() {
        let dialect = Self.unverified(panel: .claude)
        #expect(!dialect.isVerified)
        #expect(!dialect.readsPanels)
    }

    @Test("驗證過但沒有面板格式也不開放")
    func verifiedWithoutPanel() {
        let dialect = ScreenDialect(name: "test", verification: .verified(agentVersion: "1"))
        #expect(!dialect.readsPanels)
    }

    // MARK: - 面板(錄製畫面)

    @Test("Claude 方言解析 /model 面板為 model 設定;effort 滑桿為 effort 設定")
    func claudePanelsAsSessionConfig() throws {
        let dialect = Self.dialect("claude")
        let model = try #require(SlashPanelParser.parse(screen: PaneScreens.text("claude-panel-model"), dialect: dialect))
        let modelConfig = try #require(model.sessionConfig)
        #expect(modelConfig.category == .model)
        #expect(modelConfig.values.first == "Default (recommended)")
        #expect(modelConfig.currentIndex == 1)

        let effort = try #require(SlashPanelParser.parse(screen: PaneScreens.text("claude-panel-effort"), dialect: dialect))
        let effortConfig = try #require(effort.sessionConfig)
        #expect(effortConfig.category == .effort)
        #expect(effortConfig.currentIndex != nil)
    }

    @Test("通用方言與 Antigravity 不解析 Claude 的面板畫面", arguments: ["unknown-agent", "agy"])
    func otherDialectsDoNotParsePanels(name: String) {
        #expect(SlashPanelParser.parse(screen: PaneScreens.text("claude-panel-model"), dialect: Self.dialect(name)) == nil)
    }

    @Test("以 agentKind 呼叫與以方言呼叫結果相同")
    func agentKindWrapperMatches() {
        let screen = PaneScreens.text("claude-panel-model")
        #expect(SlashPanelParser.parse(screen: screen, agentKind: "claude") == SlashPanelParser.parse(screen: screen, dialect: Self.dialect("claude")))
    }
}
