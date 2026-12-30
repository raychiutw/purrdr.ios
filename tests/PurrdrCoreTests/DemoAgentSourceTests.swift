import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機的其他來源對話(#1601、#1603):指定狀態才有;可用時列得到、用參照打得開,不可用時只剩清單。
@Suite("Demo 主機:其他對話來源")
struct DemoAgentSourceTests {
    static func connection(_ state: HostServiceProtocol.AgentSourceState?) -> HTTPSHostConnection {
        HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(agentSource: state)), deviceToken: { "demo-device-token" })
    }

    @Test("沒指定就沒有來源,也沒有它的對話")
    func notConfigured() async throws {
        let snapshot = try await Self.connection(nil).readSnapshot()

        #expect(snapshot.agentSources == [])
        #expect(!snapshot.agents.contains { $0.source != nil })
    }

    @Test("可用:狀態已連接,對話能用主機給的參照讀")
    func available() async throws {
        let connection = Self.connection(.available)
        let snapshot = try await connection.readSnapshot()
        let chat = try #require(snapshot.agents.first { $0.source != nil })

        #expect(snapshot.agentSources == [AgentSourceStatus(id: "orca", name: "Orca", state: .available)])
        #expect(chat.source?.name == "Orca")
        #expect(chat.workspaceID == nil)
        let reference = try #require(chat.conversationReference)
        let stream = try await connection.openConversation(.hostReference(reference), limit: 40, maxBytes: nil, cursor: nil)
        #expect(stream.page.messages.count == 7)
        await connection.closeConversation(streamID: stream.streamID)
        await connection.disconnect()
    }

    @Test("不可用:對話留在清單上,狀態未知、沒有能力與參照", arguments: [
        (HostServiceProtocol.AgentSourceState.notRunning, AgentSourceStatus.State.notRunning),
        (.reconnectRequired, .reconnectRequired), (.unsupportedVersion, .unsupportedVersion),
    ])
    func unavailable(_ wire: HostServiceProtocol.AgentSourceState, _ state: AgentSourceStatus.State) async throws {
        let snapshot = try await Self.connection(wire).readSnapshot()
        let chat = try #require(snapshot.agents.first { $0.source != nil })

        #expect(snapshot.agentSources == [AgentSourceStatus(id: "orca", name: "Orca", state: state)])
        #expect(chat.status == .unknown)
        #expect(chat.source?.capabilities == [])
        #expect(chat.conversationReference == nil)
    }

    @Test("可用的來源對話能送出與停止:主機只回「收下」,停止後回到閒置")
    func sendAndStop() async throws {
        let connection = Self.connection(.available)
        let chat = try #require(try await connection.readSnapshot().agents.first { $0.source != nil })
        #expect(chat.source?.capabilities == [.read, .send, .answer, .stop])
        let delivery = PromptDelivery(client: HerdrClient(connection: connection))

        #expect(await delivery.send("Add basil.", to: chat) == .delivered)

        let working = try #require(try await connection.readSnapshot().agents.first { $0.source != nil })
        #expect(working.status == .working)
        let reference = try #require(working.conversationReference)
        let stream = try await connection.openConversation(.hostReference(reference), limit: 40, maxBytes: nil, cursor: nil)
        #expect(stream.page.messages.count == 9)
        await connection.closeConversation(streamID: stream.streamID)

        #expect(await delivery.stop(paneID: chat.paneID, session: chat.session?.value, allowsKeyFallback: false) == .requested)

        #expect(try await connection.readSnapshot().agents.first { $0.source != nil }?.status == .idle)
        await connection.disconnect()
    }

    @Test("另有一個群組成員:在群組發言後接得上訊息")
    func groupMember() async throws {
        let connection = Self.connection(.available)
        let member = try #require(try await connection.readSnapshot().agents.first { $0.source?.groupName != nil })
        #expect(member.source?.capabilities == [.read, .postToGroup])

        #expect(await PromptDelivery(client: HerdrClient(connection: connection)).send("Friday is mine.", to: member) == .delivered)

        let reference = try #require(member.conversationReference)
        let stream = try await connection.openConversation(.hostReference(reference), limit: 40, maxBytes: nil, cursor: nil)
        #expect(stream.page.messages.count == 4)
        await connection.closeConversation(streamID: stream.streamID)
        await connection.disconnect()
    }

    @Test("另有一個只有終端機的來源 Agent:照要的格數排;按 Tab 模擬電腦收回控制,接管拿回來")
    func terminalOnlyAgent() async throws {
        let connection = Self.connection(.available)
        #expect(await connection.hostAdvertises(.agentTerminalFit) == true)
        let agent = try #require(try await connection.readSnapshot().agents.first { $0.source?.capabilities == [.terminal] })
        #expect(agent.conversationReference == nil)

        let terminal = try await connection.openPaneTerminal(target: agent.paneID, columns: 40, rows: 20, takeover: false, userOpened: false)
        var events = terminal.events.makeAsyncIterator()
        func next() async -> String {
            guard case .frame(let frame)? = await events.next() else { return "沒有畫面" }
            return "\(frame.columns)×\(frame.rows)"
        }
        let openedGrid = await next()
        #expect(openedGrid == "40×20")

        try await terminal.send(.resize(columns: 60, rows: 25))
        let resizedGrid = await next()
        #expect(resizedGrid == "60×25")
        try await terminal.send(.bytes(Data("ls".utf8)))
        let gridAfterTyping = await next()
        #expect(gridAfterTyping == "60×25")

        try await terminal.send(.bytes(Data("\t".utf8)))
        let gridAfterTakeback = await next()
        #expect(gridAfterTakeback == "132×30")
        await terminal.release()

        let again = try await connection.openPaneTerminal(target: agent.paneID, columns: 60, rows: 25, takeover: true, userOpened: false)
        var reopened = again.events.makeAsyncIterator()
        guard case .frame(let frame)? = await reopened.next() else { Issue.record("沒有畫面"); return }
        #expect("\(frame.columns)×\(frame.rows)" == "60×25")
        await again.release()
        await connection.disconnect()
    }

    @Test("送出「ask approval」:一個核准,答了接一題提問,答完回到閒置")
    func approvalThenQuestion() async throws {
        let connection = Self.connection(.available)
        let chat = try #require(try await connection.readSnapshot().agents.first { $0.source != nil })
        let delivery = PromptDelivery(client: HerdrClient(connection: connection))
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
        _ = try await updates.next()

        #expect(await delivery.send("ask approval", to: chat) == .delivered)

        guard case .opened(let approval)? = try await updates.next() else { Issue.record("沒有核准"); return }
        #expect(approval.paneId == chat.paneID)
        #expect(approval.source == .agentSource)
        #expect(approval.permission?.options.map(\.label) == ["Allow", "Allow for this session", "Stop"])
        #expect(try await connection.readSnapshot().agents.first { $0.source != nil }?.status == .blocked)

        let receipt = try await connection.answerPermission(agentRequestID: approval.agentRequestId, choice: .option(0))
        #expect(receipt.outcome == .delivered)
        var question: HostServiceProtocol.AgentRequest?
        while question == nil {
            guard let update = try await updates.next() else { break }
            if case .opened(let opened) = update { question = opened }
        }
        let asked = try #require(question)
        #expect(asked.source == .agentSource)
        #expect(asked.question?.discussAvailable == false)

        let result = try await connection.answerQuestion(
            agentRequestID: asked.agentRequestId, action: .answer, answers: [.init(selected: ["Basil"])], note: nil)
        #expect(result.outcome == .adopted)
        #expect(try await connection.readSnapshot().agents.first { $0.source != nil }?.status == .idle)
        await connection.disconnect()
    }

    @Test("示範的來源聊天有模型清單;換模型下一輪生效,送出訊息後才換;推理強度立即生效")
    func sourceControls() async throws {
        let connection = Self.connection(.available)
        let snapshot = try await connection.readSnapshot()
        let paneID = try #require(snapshot.agents.first { $0.source?.capabilities.contains(.send) == true }).paneID
        let before = try await connection.agentControls(paneID: paneID, source: .conversationSource)
        let options = try #require(before.modelOptions)
        #expect((2...3).contains(options.count))
        let target = try #require(options.first { $0.value != before.model.knownValue })

        let switched = try await connection.switchAgentControl(
            paneID: paneID, control: .model, value: target.value, expecting: SendExpectation(), source: .conversationSource)
        #expect(switched.outcome == .nextTurn)
        #expect(switched.controls.model == before.model)

        let effort = try await connection.switchAgentControl(
            paneID: paneID, control: .effort, value: "high", expecting: SendExpectation(), source: .conversationSource)
        #expect(effort.outcome == .switched)
        #expect(effort.controls.effort.knownValue == "high")

        _ = try await connection.sendPrompt(target: paneID, text: "Add the harvest months too.", wait: nil, expecting: .none)
        let after = try await connection.agentControls(paneID: paneID, source: .conversationSource)
        #expect(after.model.knownValue == target.value)
        #expect(after.model.display == target.display)
        await connection.disconnect()
    }

}
