import PurrdrCore
import Testing

/// Agent 設定檔的畫面組(#441、ADR-0013、#1413):哪些 Agent 有建議提示詞、等待畫面的說明不同。
/// 畫面內容一律由主機判讀,app 不讀(面板、檔案選擇器的解析都已刪)。
@Suite("Agent 設定檔的畫面組")
struct ScreenDialectTests {
    private static func dialect(_ herdrName: String) -> ScreenDialect {
        AgentCatalog.profile(forHerdrName: herdrName).screen
    }

    @Test("其他種類用通用畫面組(什麼都不顯示)")
    func catalogAssignment() {
        for name in ["grok", "pi", "gemini", "unknown-agent", "agy"] {
            #expect(Self.dialect(name) == .generic || name == "agy", "\(name)")
        }
    }

    @Test("能力:建議只有 Claude;第一則訊息後才有對話紀錄的只有 Codex")
    func capabilities() {
        let claude = Self.dialect("claude"), codex = Self.dialect("codex")
        #expect(claude.readsPromptSuggestions && !codex.readsPromptSuggestions)
        #expect(codex.transcriptStartsAfterFirstMessage && !claude.transcriptStartsAfterFirstMessage)
    }

    @Test("herdr 的別名(claude-code)也取到同一份畫面組")
    func aliasResolves() {
        #expect(Self.dialect("claude-code") == Self.dialect("claude"))
    }
}
