import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 非 Agent 指令的「工作中／閒置」(#1011、spec #889 故事 22–23):Spaces 的 Tab 列帶出終端機 Pane 的 shell 活動。
@Suite("Shell 活動的列投影")
struct ShellActivityProjectionTests {
    private static func tabs(panes: [Pane], agents: [Agent] = []) -> [SpacesTab] {
        let snapshot = HostSnapshot(
            version: "0.9.5", workspaces: [Workspace(id: "w1", number: 1, label: "scratch")], agents: agents,
            tabs: [Tab(id: "w1:t1", workspaceID: "w1", number: 1, label: nil)], panes: panes)
        let source = AgentListProjection.Source(host: .demo, label: nil, snapshot: snapshot, previews: [:])
        return AgentListProjection.allSpacesSections(sources: [source], visible: []).flatMap(\.tabs)
    }

    private static func pane(_ id: String, tab: String = "w1:t1", activity: ShellActivity?) -> Pane {
        Pane(id: id, workspaceID: "w1", tabID: tab, shellActivity: activity)
    }

    @Test("單一終端機 Pane:工作中、閒置照原樣;沒有資訊是 nil")
    func singlePane() {
        #expect(Self.tabs(panes: [Self.pane("w1:p1", activity: .working)]).map(\.shellActivity) == [.working])
        #expect(Self.tabs(panes: [Self.pane("w1:p1", activity: .idle)]).map(\.shellActivity) == [.idle])
        #expect(Self.tabs(panes: [Self.pane("w1:p1", activity: nil)]).map(\.shellActivity) == [nil])
    }

    @Test("沒有 Tab 資訊的 Pane 自成一列,同樣帶出")
    func paneWithoutTab() {
        let tabs = Self.tabs(panes: [Self.pane("w1:p9", tab: "w1:t9", activity: .working)])

        #expect(tabs.map(\.shellActivity).contains(.working))
    }

    @Test("多個終端機 Pane 的 Tab:任何一個工作中就是工作中,否則有閒置就是閒置")
    func multiplePanes() {
        #expect(Self.tabs(panes: [Self.pane("w1:p1", activity: .idle), Self.pane("w1:p2", activity: .working)]).map(\.shellActivity) == [.working])
        #expect(Self.tabs(panes: [Self.pane("w1:p1", activity: .idle), Self.pane("w1:p2", activity: nil)]).map(\.shellActivity) == [.idle])
    }

    @Test("Tab 裡有 Agent:不顯示 shell 活動")
    func tabWithAgentIgnoresActivity() {
        let agent = Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .idle, tabID: "w1:t1")
        let tabs = Self.tabs(panes: [Self.pane("w1:p1", activity: .working)], agents: [agent])

        #expect(tabs.map(\.shellActivity) == [nil])
    }
}
