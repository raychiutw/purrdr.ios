import Foundation
import PurrdrCore
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 新增聊天的 `agent.start` 也帶送出識別碼(#892):斷線後沿用同一個重送,主機服務不會啟動兩次。
@Suite("冪等啟動")
struct IdempotentStartTests {
    private actor Starts {
        private(set) var keys: [String?] = []
        private var failures: [any Error]

        init(failures: [any Error]) { self.failures = failures }

        func start(_ request: AgentStartRequest) throws -> Bool {
            keys.append(request.idempotencyKey)
            if !failures.isEmpty { throw failures.removeFirst() }
            return true
        }
    }

    private struct Connection: ForwardingHostConnection {
        let base: any HostConnection
        let starts: Starts

        func createWorkspace(cwd: String, label: String?) async throws -> NewWorkspace {
            NewWorkspace(workspace: CreatedWorkspace(workspaceID: "w4", rootPaneID: "w4:p1"))
        }
        func startAgent(_ request: AgentStartRequest) async throws -> Bool { try await starts.start(request) }
        func supportsIdempotentSend() async -> Bool { true }
    }

    private static func start(failures: [any Error], sleeper: RecordingSleeper) async throws -> [String?] {
        let starts = Starts(failures: failures)
        let client = HerdrClient(connection: Connection(base: FakeHostConnection(), starts: starts))
        let launcher = NewChatLauncher(client: client, folders: StubNewChatFolders(), sleep: sleeper.sleep)
        _ = try await launcher.start(NewChatRequest(folder: "/Users/demo/ledger", agent: .claude))
        return await starts.keys
    }

    @Test("啟動中斷線:用同一個送出識別碼退避重送")
    func resendsStartWithSameKey() async throws {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let keys = try await Self.start(failures: [HostServiceError.connectionLost], sleeper: sleeper)

        #expect(keys.count == 2)
        #expect(keys.first??.isEmpty == false)
        #expect(Set(keys).count == 1)
        #expect(await sleeper.requested == [.seconds(1)])
    }

    @Test("agent_pane_busy 是主機的回覆(會記在識別碼上):再試要用新的識別碼")
    func busyRetryUsesNewKey() async throws {
        let keys = try await Self.start(
            failures: [HerdrError.herdr(code: "agent_pane_busy", message: "busy")], sleeper: RecordingSleeper(fires: { _ in true }))

        #expect(keys.count == 2)
        #expect(keys.first??.isEmpty == false)
        #expect(Set(keys).count == 2)
    }
}
