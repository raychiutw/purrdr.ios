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

    @Test(arguments: ["claude", "codex", "agy"])
    func agentStyleMatchesCatalog(code: String) {
        let avatar = AgentCatalog.profile(for: AgentID(herdrName: code)).presentation.avatar
        let style = AgentAvatarStyle.style(forAgent: code)
        #expect(style.letter == avatar.letter)
        #expect([style.red, style.green, style.blue] == [avatar.normal.red, avatar.normal.green, avatar.normal.blue])
    }

    @Test func rowFallsBackWithoutWorkspace() {
        let row = LiveActivityRow(id: "p", agent: "codex", state: .running, host: nil, pairing: "k", approvalId: nil, updatedAt: 0)
        #expect(row.avatarInitials == "X")
    }
}
