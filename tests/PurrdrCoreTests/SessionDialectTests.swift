import PurrdrCore
import Testing

/// Agent 設定檔的 session 組(#442、ADR-0013):新聊天、恢復與 session 標題規則。
@Suite("Agent 設定檔的 session 組")
struct SessionDialectTests {
    private static func session(_ herdrName: String) -> SessionDialect {
        AgentCatalog.profile(forHerdrName: herdrName).session
    }

    @Test("新聊天可啟動的種類與順序:Claude、Codex、Grok、Antigravity、Pi、OMP;herdr 的 kind 是正式名稱")
    func startableAgents() {
        #expect(AgentCatalog.startableAgents == [.claude, .codex, .grok, .agy, .pi, .omp])
        #expect(AgentCatalog.startableAgents.map(\.canonicalName) == ["claude", "codex", "grok", "agy", "pi", "omp"])
        #expect(Set(AgentCatalog.startableAgents) == Set(AgentID.allCases.filter { AgentCatalog.profile(for: $0).session.startsNewChat }))
        for name in ["gemini", "opencode", "copilot", "cursor", "unknown-agent"] {
            #expect(!Self.session(name).startsNewChat, "\(name)")
        }
    }

    @Test("啟動參數:權限模式旗標只有 Claude Code")
    func permissionFlag() {
        #expect(Self.session("claude").permissionModeFlag == "--permission-mode")
        for name in ["codex", "grok", "agy", "pi", "omp", "gemini"] {
            #expect(Self.session(name).permissionModeFlag == nil, "\(name)")
        }
    }

    @Test("恢復:只有 Claude Code 與 Codex,主機服務的種類是正式名稱")
    func resume() {
        #expect(Self.session("claude").resumeKind == "claude")
        #expect(Self.session("codex").resumeKind == "codex")
        for name in ["grok", "agy", "pi", "omp", "gemini", "unknown-agent"] {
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
        for name in ["claude", "codex", "grok", "pi", "gemini", "unknown-agent"] {
            #expect(Self.session(name).resumeConversationFlag == nil && Self.session(name).continueFlag == nil, Comment(rawValue: name))
        }
    }

    @Test("session 標題:Claude 與其他種類取 herdr 的 title,沒有才取終端機標題")
    func defaultTitle() {
        let claude = Self.session("claude")
        #expect(claude.title(sessionTitle: "整理標籤", terminalTitle: "terminal") == "整理標籤")
        #expect(claude.title(sessionTitle: nil, terminalTitle: "  修 bug  ") == "修 bug")
        #expect(Self.session("unknown-agent").title(sessionTitle: nil, terminalTitle: "x") == "x")
    }

    @Test("session 標題:預設終端機標題、resume 指令與像 session id 的字串都不算")
    func rejectedTitles() {
        let claude = Self.session("claude")
        for rejected in ["Claude Code", "claude", "claude --resume abc", "x --continue", "codex resume 019a", "agy", "omp", "grok",
                         "deadbeef-1234 something", "   "] {
            #expect(claude.title(sessionTitle: nil, terminalTitle: rejected) == nil, "\(rejected)")
        }
    }

    @Test("session 標題:Codex 取終端機標題去掉結尾「 | 資料夾」,不用被截斷的 title")
    func codexTitle() {
        let codex = Self.session("codex")
        #expect(codex.title(sessionTitle: "被截斷的第一個 prompt…", terminalTitle: "修正匯出 | ledger") == "修正匯出")
        #expect(codex.title(sessionTitle: "被截斷", terminalTitle: "沒有分隔") == nil)
        #expect(codex.title(sessionTitle: "被截斷", terminalTitle: nil) == nil)
    }

    @Test("session 標題:Grok 取終端機標題去掉前導 spinner、Action Required 與「 - grok」")
    func grokTitle() {
        let grok = Self.session("grok")
        #expect(grok.title(sessionTitle: "忽略", terminalTitle: "⠋ 整理筆記 - grok") == "整理筆記")
        #expect(grok.title(sessionTitle: nil, terminalTitle: "Action Required 整理筆記 - Grok") == "整理筆記")
        #expect(grok.title(sessionTitle: nil, terminalTitle: "grok") == nil)
    }

    @Test("每份設定檔的 session 組都標明驗證狀態")
    func verification() {
        #expect(Self.session("claude").verification == .verified(agentVersion: "Claude Code 2.1.300–2.1.325"))
        #expect(Self.session("grok").verification == .unverified(documentedFor: "Grok 1.0.52"))
    }

    /// #923:標題判斷改成不用 regex。與原本的實作(regex 版,抄在這裡當對照)逐案相同。
    private static func referenceTitle(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        if ["claude code", "claude", "codex", "grok", "omp", "agy"].contains(lowered) { return nil }
        if lowered.contains("--resume") || lowered.contains("--continue") || lowered.hasPrefix("codex resume") { return nil }
        if lowered.contains(/[0-9a-f]{8}-[0-9a-f]{4}/) { return nil }
        return trimmed
    }

    @Test("預設標題與 session id 判斷:固定案例")
    func defaultTitleTable() {
        let session = Self.session("claude")
        let cases: [(String, Bool)] = [
            ("Claude Code", true), ("claude", true), ("  Codex ", true), ("claude --resume", true), ("codex resume abc", true),
            ("12345678-1234", true), ("AbCdEf12-ABCD-x", true), ("x12345678-abcdy", true), ("1234567-1234", false),
            ("12345678-123", false), ("12345678–1234", false), ("12345678 -1234", false), ("fix bug 12345678-12", false),
            ("整理 deadbeef-cafe 的標籤", true), ("deadbeeg-cafe", false), ("a\u{301}2345678-1234", false), ("整理植物照片", false),
        ]
        for (text, isDefault) in cases {
            #expect(session.title(sessionTitle: nil, terminalTitle: text) == (isDefault ? nil : text.trimmingCharacters(in: .whitespaces)), "\(text)")
        }
    }

    @Test("預設標題與 session id 判斷:隨機字串與 regex 版逐案相同")
    func defaultTitleMatchesRegexReference() {
        let session = Self.session("claude")
        let alphabet: [Character] = ["0", "1", "9", "a", "f", "A", "F", "g", "-", "-", " ", "x", "整", "\u{FF11}", "\u{301}", "e"]
        var seeded = SeededGenerator(seed: 923)
        for _ in 0..<20_000 {
            let length = Int.random(in: 1...26, using: &seeded)
            let text = String((0..<length).map { _ in alphabet.randomElement(using: &seeded)! })
            #expect(session.title(sessionTitle: nil, terminalTitle: text) == Self.referenceTitle(text), "\(text.debugDescription)")
        }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
