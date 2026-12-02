import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機改成主機服務的傳輸 adapter(#775):走與真主機同一份協定，不連網。
@Suite("Demo 主機服務傳輸")
struct DemoHostServiceTransportTests {
    private func makeConnection(host: DemoHost = DemoHost(sleep: { _ in })) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
    }

    @Test("握手回報主機服務版本與主機 ID，不唯讀")
    func handshakeReportsDemoHostService() async throws {
        let connection = makeConnection()

        let welcome = try await connection.hostServiceInfo()

        #expect(welcome.protocolVersion == HostServiceProtocol.version)
        #expect(welcome.readOnly == false)
        #expect(welcome.hostId?.isEmpty == false)
    }

    @Test("Agent 列表經協定回三個範例 workspace 與各自狀態")
    func agentListComesOverTheProtocol() async throws {
        let connection = makeConnection()

        let snapshot = try await connection.readSnapshot()

        #expect(snapshot.workspaces.compactMap(\.label) == ["ledger", "weather-app", "notes"])
        let statusByPane = Dictionary(uniqueKeysWithValues: snapshot.agents.map { ($0.paneID, $0.status) })
        #expect(statusByPane["w1:p1"] == .done)
        #expect(statusByPane["w2:p1"] == .blocked)
        #expect(statusByPane["w3:p1"] == .working)
        #expect(snapshot.agents.first { $0.paneID == "w1:p1" }?.sessionID == "d3m0d3m0-0000-4000-8000-000000000001")
    }

    @Test("對 notes 送 Esc 後，事件串流收到它的狀態變更")
    func stoppingNotesPublishesStatusEvent() async throws {
        let connection = makeConnection()
        var events = try await connection.subscribeToEvents([.agentStatusChanged(paneID: "w3:p1")]).makeAsyncIterator()
        #expect(try await events.next() == .subscriptionStarted)

        try await connection.sendKeys(paneID: "w3:p1", keys: ["esc"], expecting: .none)

        #expect(try await events.next() == .event(name: "pane.agent_status_changed", paneID: "w3:p1"))
    }

    @Test("對完成的 agent 送 prompt 成功;對不存在的 pane 丟錯誤")
    func promptDeliveredOrRejected() async throws {
        let connection = makeConnection()

        _ = try await connection.sendPrompt(target: "w1:p1", text: "hello", wait: nil, expecting: .none)

        await #expect(throws: (any Error).self) {
            _ = try await connection.sendPrompt(target: "w9:p9", text: "hello", wait: nil, expecting: .none)
        }
    }

    @Test("協定沒涵蓋的操作照實回報 Demo 不支援，不退回別條路")
    func unsupportedOperationIsReportedHonestly() async throws {
        let connection = makeConnection()

        await #expect(throws: (any Error).self) {
            _ = try await connection.openPaneTerminal(target: "w1:p1", columns: 80, rows: 24, takeover: false)
        }
    }
}
