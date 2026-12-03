import Foundation
@testable import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// SSH 主機的 workspace／tab／啟動 Agent／續接清單改走主機服務,不再經 SSH 的 herdr wire(#783)。
@Suite("SSH 主機的工作區操作走主機服務", .timeLimit(.minutes(1)))
struct ServiceRoutedOperationsTests {
    struct Fixture {
        let ssh = FakeHostConnection()
        let service = FakeHostConnection()
        var routed: ServiceRoutedHostConnection { ServiceRoutedHostConnection(legacy: ssh, hostService: service) }
    }

    @Test("重新命名、關閉、建立 workspace 與 tab 走主機服務")
    func workspaceAndTabOperations() async throws {
        let fixture = Fixture()
        await fixture.service.stub(.workspaceRename)
        await fixture.service.stub(.tabRename)
        await fixture.service.stub(.tabClose)
        await fixture.service.stub(.workspaceClose)
        await fixture.service.stub(.worktreeCreate, CreatedWorkspace(workspaceID: "w9", rootPaneID: "w9:p1"))
        await fixture.service.stub(.workspaceCreate, NewWorkspace(workspace: CreatedWorkspace(workspaceID: "w8", rootPaneID: "w8:p1")))
        await fixture.service.stub(.tabCreate, CreatedTab(workspaceID: "w1", tabID: "w1:t2", rootPaneID: "w1:p2"))

        try await fixture.routed.renameWorkspace("w1", to: "A")
        try await fixture.routed.renameTab("w1:t1", to: "B")
        try await fixture.routed.closeTab("w1:t1")
        try await fixture.routed.closeWorkspace("w1")
        let worktree = try await fixture.routed.createWorktree(from: "w1", branch: "x")
        let workspace = try await fixture.routed.createWorkspace(cwd: "/tmp/a", label: nil)
        let tab = try await fixture.routed.createTab(in: "w1", label: nil)

        #expect(worktree.workspaceID == "w9")
        #expect(workspace.workspace.workspaceID == "w8")
        #expect(tab.tabID == "w1:t2")
        #expect(await fixture.service.typedCalls.count == 7)
        #expect(await fixture.ssh.typedCalls.isEmpty)
    }

    @Test("啟動 Agent、續接清單、等待、啟動狀態走主機服務")
    func agentOperations() async throws {
        let fixture = Fixture()
        await fixture.service.stub(.agentStart, true)
        await fixture.service.stub(.sessionsList, [ResumableSession(id: "s1", modified: nil, summary: nil)])
        await fixture.service.stub(.agentWait, true)
        await fixture.service.stub(.agentLaunchState, AgentLaunchState(status: .idle, launchPending: false, interactiveReady: true))

        let request = AgentStartRequest(name: "n", kind: "claude", paneID: "w1:p1", arguments: [], timeout: .seconds(5))
        #expect(try await fixture.routed.startAgent(request))
        #expect(try await fixture.routed.listSessions(cwd: "/w", agent: "claude").map(\.id) == ["s1"])
        #expect(try await fixture.routed.waitForAgent(target: "w1:p1", until: [.idle], timeout: .seconds(1)))
        #expect(try await fixture.routed.agentLaunchState(target: "w1:p1").isReady)
        #expect(await fixture.service.typedCalls.count == 4)
        #expect(await fixture.ssh.typedCalls.isEmpty)
    }

    @Test("主機服務版本取自主機服務(SSH 本身沒有),新增聊天才會走主機服務的就緒判斷")
    func hostServiceVersionComesFromService() async throws {
        let fixture = Fixture()
        await fixture.service.setHostServiceVersion("0.19.0")
        await fixture.ssh.setHostServiceVersion(nil)
        #expect(try await fixture.routed.hostServiceVersion() == "0.19.0")
    }
}
