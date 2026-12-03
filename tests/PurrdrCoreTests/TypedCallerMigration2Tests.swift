import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 型別化主機連線 2/3 第二批(#595):`HerdrClient` 的結構與 Agent 操作(prompt、workspace、tab、worktree、啟動 agent、續接清單…)
/// 經連線的型別化操作;HTTPS 直接對應主機服務訊息,SSH 沿用 herdr NDJSON。
@Suite("上層呼叫端改用型別化操作(第二批)", .timeLimit(.minutes(1)))
struct TypedCallerMigration2Tests {
    static let ok = Data(#"{"id":"x","result":{"type":"ok"}}"#.utf8)

    // MARK: - HerdrClient 經型別化操作(#776:記憶體傳輸;HTTPS 沒有的操作與 createWorkspace 的 root tab 命名仍用 FakeHostConnection)

    @Test("HerdrClient 的 workspace／tab 操作送出對應的主機服務訊息,參數原樣交給主機")
    func structureOperations() async throws {
        let service = InMemoryHostService { message in
            switch message {
            case .workspaceRename(let request): [.workspaceRenameResult(.init(requestId: request.requestId))]
            case .tabRename(let request): [.tabRenameResult(.init(requestId: request.requestId))]
            case .tabClose(let request): [.tabCloseResult(.init(requestId: request.requestId))]
            case .workspaceClose(let request): [.workspaceCloseResult(.init(requestId: request.requestId))]
            default: []
            }
        }
        let client = HerdrClient(connection: Self.inMemoryConnection(over: service))

        try await client.renameWorkspace("w1", to: "garden")
        try await client.renameTab("w1:t1", to: "logs")
        try await client.closeTab("w1:t1")
        try await client.closeWorkspace("w1")

        try #require(service.requests.count == 4)
        guard case .workspaceRename(let workspaceRename) = service.requests[0], case .tabRename(let tabRename) = service.requests[1],
            case .tabClose(let tabClose) = service.requests[2], case .workspaceClose(let workspaceClose) = service.requests[3]
        else {
            Issue.record("預期依序送出 workspace.rename、tab.rename、tab.close、workspace.close,實際是 \(service.requests)")
            return
        }
        #expect(workspaceRename.workspaceId == "w1" && workspaceRename.label == "garden")
        #expect(tabRename.tabId == "w1:t1" && tabRename.label == "logs")
        #expect(tabClose.tabId == "w1:t1")
        #expect(workspaceClose.workspaceId == "w1")
    }

    @Test("建立 workspace:tabLabel 用結果裡的 root tab id 補命名")
    func createWorkspaceNamesRootTab() async throws {
        let connection = FakeHostConnection()
        let created = Data(
            #"{"id":"x","result":{"type":"workspace_created","workspace":{"workspace_id":"w9"},"root_pane":{"pane_id":"w9:p1","tab_id":"w9:t1"}}}"#.utf8)
        await connection.expect(.workspaceCreate, wire: created)
        await connection.expect(.tabRename, wire: Self.ok)

        let workspace = try await HerdrClient(connection: connection).createWorkspace(cwd: "/Users/demo/p", label: "p", tabLabel: "chat")

        #expect(workspace == CreatedWorkspace(workspaceID: "w9", rootPaneID: "w9:p1"))
        #expect(await connection.typedCalls == ["createWorkspace /Users/demo/p p", "renameTab w9:t1 chat"])
    }

    @Test("prompt、啟動 agent、續接清單送出對應的主機服務訊息,回應換成領域型別")
    func agentOperations() async throws {
        let service = InMemoryHostService { message in
            switch message {
            case .agentPrompt(let request): [.agentPromptResult(.init(requestId: request.requestId, delivery: "written_to_pty"))]
            case .agentStart(let request): [.agentStartResult(.init(requestId: request.requestId, launchPending: true))]
            case .sessionsList(let request):
                [.sessionsListResult(.init(requestId: request.requestId, sessions: [.init(id: "s1", modified: "2026-11-25T01:02:03Z")]))]
            default: []
            }
        }
        let client = HerdrClient(connection: Self.inMemoryConnection(over: service))

        let reply = try await client.prompt(target: "w1:p1", text: "hi", wait: nil)
        let ready = try await client.startAgent(name: "n", kind: "claude", paneID: "w1:p1", arguments: [], timeout: .seconds(5))
        let sessions = try await client.listSessions(cwd: "/Users/demo/p", agent: "claude")

        #expect(reply.writtenOnly)
        #expect(!ready)
        #expect(sessions.map(\.id) == ["s1"])
        try #require(service.requests.count == 3)
        guard case .agentPrompt(let prompt) = service.requests[0], case .agentStart(let start) = service.requests[1],
            case .sessionsList(let list) = service.requests[2]
        else {
            Issue.record("預期依序送出 agent.prompt、agent.start、sessions.list,實際是 \(service.requests)")
            return
        }
        #expect(prompt.paneId == "w1:p1" && prompt.text == "hi")
        #expect(start.paneId == "w1:p1" && start.kind == "claude" && start.name == "n")
        #expect(list.cwd == "/Users/demo/p")
    }

    @Test("ping 讀握手回報的 herdr 版本")
    func pingReadsHerdrVersionFromWelcome() async throws {
        let service = InMemoryHostService()

        #expect(try await HerdrClient(connection: Self.inMemoryConnection(over: service)).ping() == "0.9.5")
    }

    // MARK: - HTTPS 直接對應主機服務訊息

    private static func inMemoryConnection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    private static func connection(to service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    @Test("HTTPS 沒有的操作(整合清單、在場回報、等待、就緒狀態)直接丟 unsupported,不送出")
    func httpsUnsupportedOperations() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.15.0"))
        defer { Task { await service.stop() } }
        let connection = Self.connection(to: service)

        await #expect(throws: HostServiceError.unsupported("integration.list")) { _ = try await connection.listIntegrations() }
        await #expect(throws: HostServiceError.unsupported("pane.report_metadata")) {
            try await connection.reportPresence(paneID: "w1:p1", model: nil, seq: 1)
        }
        await #expect(throws: HostServiceError.unsupported("agent.get")) { _ = try await connection.agentLaunchState(target: "w1:p1") }
        await #expect(throws: HostServiceError.unsupported("agent.wait")) {
            _ = try await connection.waitForAgent(target: "w1:p1", until: [.idle], timeout: .seconds(1))
        }
        #expect(!service.log.messages.contains { $0.contains("integration.list") || $0.contains("agent.get") })
    }

    @Test("HTTPS 事件訂閱:直接送出 HerdrEvent(先 subscriptionStarted,再主機推的事件),不經 herdr 事件行")
    func httpsSubscribeToEvents() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.15.0"))
        defer { Task { await service.stop() } }

        let events = try await Self.connection(to: service).subscribeToEvents([.agentStatusChanged(paneID: "w1:p6")])
        service.pushEvent("pane_agent_status_changed", paneID: "w1:p6")
        var iterator = events.makeAsyncIterator()

        #expect(try await iterator.next() == .subscriptionStarted)
        #expect(try await iterator.next() == .event(name: "pane_agent_status_changed", paneID: "w1:p6"))
    }

    @Test("HTTPS 建立 workspace:回 workspace 與 root pane,沒有 root tab id(呼叫端略過 tab 命名)")
    func httpsCreateWorkspaceHasNoRootTab() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion))
        defer { Task { await service.stop() } }

        let created = try await Self.connection(to: service).createWorkspace(cwd: "/Users/demo/p", label: nil)

        #expect(created == NewWorkspace(workspace: CreatedWorkspace(workspaceID: "w1", rootPaneID: "w1:p1"), rootTabID: nil))
    }

    @Test("HTTPS 送 prompt:等待帶 working／blocked;比對 session 在主機會比對時帶")
    func httpsPromptWaitAndExpectation() async throws {
        let service = try await FakeHostService.start(.init(promptDelivery: "written_to_pty", hostServiceVersion: FakeHostService.currentVersion, paneSessions: ["w1:p1": "s-1"]))
        defer { Task { await service.stop() } }

        let reply = try await Self.connection(to: service).sendPrompt(
            target: "w1:p1", text: "hi", wait: .seconds(3), expecting: SendExpectation(session: "s-1"))

        #expect(reply.writtenOnly)
        let messages = service.log.messages.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let sent = try #require(messages.last { $0["type"] as? String == "agent.prompt" })
        #expect(sent["pane_id"] as? String == "w1:p1")
        #expect(sent["expected_session"] as? String == "s-1")
        let wait = try #require(sent["wait"] as? [String: Any])
        #expect(wait["until"] as? [String] == ["working", "blocked"])
        #expect(wait["timeout_ms"] as? Int == 3000)
    }

    @Test("HTTPS 續接清單:未知的 agent 種類在送出前丟 unsupported;已知種類換成 Date 與摘要")
    func httpsListSessions() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion))
        defer { Task { await service.stop() } }
        let connection = Self.connection(to: service)

        await #expect(throws: HostServiceError.unsupported("sessions.list")) { _ = try await connection.listSessions(cwd: "/p", agent: "gemini") }
        let sessions = try await connection.listSessions(cwd: "/Users/demo/p", agent: "claude")
        #expect(!sessions.isEmpty)
        #expect(sessions.allSatisfy { $0.modified != nil })
    }

    // MARK: - SSH 沿用 herdr NDJSON

    @Test("SSH 的型別化 prompt:一行 agent.prompt(不帶比對欄位),回應換成 PromptReply")
    func sshPrompt() async throws {
        let host = FakeHost()
        let reply = FakeReply(
            stdout: Data(#"{"id":"purrdr:agent.prompt","result":{"type":"agent_prompted","delivery":"written_to_pty"}}"#.utf8 + [0x0A]),
            trigger: .afterStdinLine)
        await host.expect(TypedHostConnectionTests.bridgeCommand, reply: reply)

        let result = try await SSHHostConnection(channel: host).sendPrompt(
            target: "w1:p1", text: "hi", wait: nil, expecting: SendExpectation(session: "s"))

        #expect(result.writtenOnly)
        let stdin = try #require(await host.executions.first?.stdinText)
        #expect(stdin.contains(#""method":"agent.prompt""#) && !stdin.contains("expected_session"))
    }
}
