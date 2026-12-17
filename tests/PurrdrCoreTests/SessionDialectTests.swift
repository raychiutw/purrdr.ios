import PurrdrCore
import Testing

/// Agent 設定檔的 session 組(#442、ADR-0013):新聊天、恢復與 session 標題規則。
@Suite("Agent 設定檔的 session 組")
struct SessionDialectTests {
    private static func session(_ herdrName: String) -> SessionDialect {
        AgentCatalog.profile(forHerdrName: herdrName).session
    }

    @Test("新聊天可啟動的種類與順序:Claude、Codex、Antigravity;herdr 的 kind 是正式名稱")
    func startableAgents() {
        #expect(AgentCatalog.startableAgents == [.claude, .codex, .agy])
        #expect(AgentCatalog.startableAgents.map(\.canonicalName) == ["claude", "codex", "agy"])
        #expect(Set(AgentCatalog.startableAgents) == Set(AgentID.allCases.filter { AgentCatalog.profile(for: $0).session.startsNewChat }))
        for name in ["gemini", "opencode", "copilot", "cursor", "unknown-agent"] {
            #expect(!Self.session(name).startsNewChat, "\(name)")
        }
    }

    @Test("啟動參數:權限模式旗標只有 Claude Code")
    func permissionFlag() {
        #expect(Self.session("claude").permissionModeFlag == "--permission-mode")
        for name in ["codex", "agy", "gemini"] {
            #expect(Self.session(name).permissionModeFlag == nil, "\(name)")
        }
    }

    @Test("恢復:只有 Claude Code 與 Codex,主機服務的種類是正式名稱")
    func resume() {
        #expect(Self.session("claude").resumeKind == "claude")
        #expect(Self.session("codex").resumeKind == "codex")
        for name in ["agy", "gemini", "unknown-agent"] {
            #expect(Self.session(name).resumeKind == nil, "\(name)")
        }
        #expect(AgentID.claude.supportsResume && AgentID.codex.supportsResume && !AgentID.agy.supportsResume)
    }

    @Test("Antigravity 恢復:啟動旗標 --conversation <id> 與 -c;主機服務還不能列出 agy 的過去 session(resumeKind 為 nil)")
    func antigravityResumeFlags() {
        let agy = Self.session("agy")
        #expect(agy.resumeConversationFlag == "--conversation")
        #expect(agy.continueFlag == "-c")
        #expect(agy.startsNewChat)
        #expect(agy.resumeKind == nil)
        for name in ["claude", "codex", "gemini", "unknown-agent"] {
            #expect(Self.session(name).resumeConversationFlag == nil && Self.session(name).continueFlag == nil, Comment(rawValue: name))
        }
    }

    @Test("每份設定檔的 session 組都標明驗證狀態")
    func verification() {
        #expect(Self.session("claude").verification == .verified(agentVersion: "Claude Code 2.1.300–2.1.325"))
        #expect(Self.session("codex").verification == .verified(agentVersion: "Codex 0.157–0.163"))
    }
}
