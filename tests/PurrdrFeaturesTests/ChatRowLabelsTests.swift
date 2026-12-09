import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 單一列表(#1224、ADR-0028):聊天列上主機與 Agent 的縮寫規則集中在 `ChatRowLabels`。
@Suite("聊天列縮寫規則")
struct ChatRowLabelsTests {
    @Test("主機名稱最多 8 個字:短的照原樣,長的截斷並以刪節號結尾")
    func hostNameLimit() {
        #expect(ChatRowLabels.hostName("Studio") == "Studio")
        #expect(ChatRowLabels.hostName("Studio Mac") == "Studio…")
        #expect(ChatRowLabels.hostName("12345678") == "12345678")
        #expect(ChatRowLabels.hostName("123456789") == "1234567…")
        #expect(ChatRowLabels.hostName("  Mac  ") == "Mac")
        #expect(ChatRowLabels.hostName("我的工作用電腦主機").count == 8)
    }

    @Test("Agent 短名:Claude Code 縮成 Claude,其他照顯示名稱")
    func agentShortName() {
        #expect(ChatRowLabels.agentName(AgentID.claude) == "Claude")
        #expect(ChatRowLabels.agentName(AgentID.codex) == "Codex")
    }

    @Test("第二行:主機 · Workspace · Agent 短名;沒有 Agent 就只有主機與 Workspace")
    func locationLine() {
        #expect(ChatRowLabels.location(hostName: "Studio Mac", workspace: "ledger", agent: .claude) == "Studio… · ledger · Claude")
        #expect(ChatRowLabels.location(hostName: "Demo", workspace: "ledger", agent: nil) == "Demo · ledger")
    }

    @Test("有主機與 Workspace 資訊的 Tab,聊天列第二行是位置,沒有的維持原本內容")
    func rowContentCarriesLocation() {
        var tab = SpacesTab(
            host: .demo, key: "w1:t2", title: "Tab 2", target: .pane(ChatRoute(host: .demo, paneID: "w1:p1")),
            avatar: .agent(kind: "claude", status: .working), tabName: "Tab 2", contentTitle: "Tab 2")
        #expect(ChatRowContent(tab: tab).lines == [.title("Tab 2")])
        tab.hostName = "Studio Mac"
        tab.workspace = "ledger"
        #expect(ChatRowContent(tab: tab).lines == [.title("Tab 2"), .location("Studio… · ledger · Claude")])
        #expect(ChatRowContent(tab: tab).statusText == String(localized: AgentStatus.working.title))
    }
}
