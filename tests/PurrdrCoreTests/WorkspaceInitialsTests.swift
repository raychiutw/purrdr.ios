import PurrdrCore
import PurrdrNotificationContent
import Testing

@Suite("Workspace 縮寫")
struct WorkspaceInitialsTests {
    @Test(arguments: [
        ("記帳", "記"), ("weather app", "WA"), ("weather-app", "WA"), ("weather_app", "WA"), ("weather.app", "WA"),
        ("weatherApp", "WA"), ("ledger", "Le"), ("Ledger", "Le"), ("x", "X"), ("a b c", "AB"),
        ("3d viewer", "DV"), ("123 ledger", "Le"), ("--notes", "No"), ("🚀 launch", "La"), ("記帳 app", "記"),
    ])
    func workspaceRules(workspace: String, expected: String) {
        #expect(WorkspaceInitials.make(workspace: workspace, tab: "tab", agentLetter: "C") == expected)
    }

    @Test(arguments: [("123", "build tests", "B"), ("🚀", "記帳", "記"), ("", "notes", "N"), (nil, "x", "X")] as [(String?, String?, String)])
    func fallsBackToTab(workspace: String?, tab: String?, expected: String) {
        #expect(WorkspaceInitials.make(workspace: workspace, tab: tab, agentLetter: "C") == expected)
    }

    @Test(arguments: [(nil, nil), ("", ""), ("🚀", "42"), ("  ", nil)] as [(String?, String?)])
    func fallsBackToAgentLetter(workspace: String?, tab: String?) {
        #expect(WorkspaceInitials.make(workspace: workspace, tab: tab, agentLetter: "C") == "C")
    }

    /// 目錄裡每一種 Agent(含沒有專屬色票的)小工具查到的字母與底色,都和核心的頭像一致。
    @Test(arguments: AgentID.allCases)
    func widgetStyleMatchesCatalog(id: AgentID) {
        let presentation = AgentCatalog.profile(for: id).presentation
        let avatar = presentation.avatar
        let style = AgentAvatarStyle.style(forAgent: id.canonicalName)
        #expect(AgentAvatar(style) == avatar)
        #expect(AgentAvatarStyle.letter(forAgent: id.canonicalName) == AgentAvatarStyle.resolveLetter(avatar.letter, displayName: presentation.displayName))
    }

    /// 正式名稱與每個別名,小工具都查得到和核心一樣的色票與顯示字母;別名表的每個鍵都是真的種類。
    @Test(arguments: AgentID.allCases)
    func aliasesResolveLikeTheCore(id: AgentID) {
        let expected = AgentCatalog.profile(for: id).presentation.avatar
        for name in [id.canonicalName] + (AgentNames.aliases[id.canonicalName] ?? []) {
            #expect(AgentID(herdrName: name) == id, "\(name)")
            #expect(AgentAvatar(AgentAvatarStyle.style(forAgent: name)) == expected, "\(name)")
            #expect(AgentNames.canonical(name) == id.canonicalName, "\(name)")
        }
    }

    @Test func aliasTableKeysAreCanonicalNames() {
        let canonical = Set(AgentID.allCases.map(\.canonicalName))
        #expect(Set(AgentNames.aliases.keys).isSubset(of: canonical))
    }

    @Test func rowFallsBackWithoutWorkspace() {
        let row = LiveActivityRow(id: "p", agent: "codex", state: .running, host: nil, pairing: "k", approvalId: nil, updatedAt: 0)
        #expect(row.avatarInitials == "X")
        let unknown = LiveActivityRow(id: "p", agent: "mystery", state: .running, host: nil, pairing: "k", approvalId: nil, updatedAt: 0)
        #expect(unknown.avatarInitials == "M")
    }
}
