import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 聊天 model 測試共用的假主機組裝(原本在「回答需要你」測試裡;畫面判讀移到主機後,只剩組裝與輪詢的小工具,ADR-0037)。
/// herdr 走假主機;畫面是依規格手寫的(`PaneScreens`)。**不對任何真實 agent 送按鍵。**
@MainActor
enum ConversationSetup {
    static let bridge = HerdrCommand.bridge()
    static let paneID = ConversationModelTests.paneID

    final class RecordingHaptics: Haptics {
        private(set) var played: [HapticFeedback] = []
        func play(_ feedback: HapticFeedback) { played.append(feedback) }
    }

    struct Setup {
        let host: RoutingHost
        let shell: LocalShellHost
        let model: ConversationModel
        let clock: TestClock
        let haptics: RecordingHaptics
        let sleeper: RecordingSleeper
    }

    static func setup(sleeper: RecordingSleeper = RecordingSleeper(), modelCatalog: (any ModelCatalogProviding)? = nil,
        links: ConversationModel.HostLinks = .init()
    ) throws -> Setup {
        let shell = try LocalShellHost.temporary()
        try shell.write(ConversationModelTests.fixture, to: ConversationModelTests.transcriptPath)
        let host = RoutingHost(shell: shell)
        let clock = TestClock()
        let haptics = RecordingHaptics()
        let model = ConversationModel(
            client: HerdrClient(channel: host, sleep: sleeper.sleep), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)), paneID: paneID,
            knownSessionID: ConversationModelTests.sessionID, cache: InMemoryConversationCache(), clock: clock.clock,
            haptics: haptics, links: links, modelCatalog: modelCatalog, sleep: sleeper.sleep
        )
        return Setup(host: host, shell: shell, model: model, clock: clock, haptics: haptics, sleeper: sleeper)
    }

    static func snapshot(status: String, kind: String = "claude", session: Bool = true) -> FakeReply {
        ConversationModelTests.snapshot { agent in
            agent["agent_status"] = status
            agent["agent"] = kind
            if !session { agent.removeValue(forKey: "agent_session") }
        }
    }

    /// 一次輪詢：snapshot,接著讀畫面。
    static func expectPoll(_ setup: Setup, status: String = "blocked", kind: String = "claude", screen: String?) async {
        await setup.host.bridge.expect(bridge, reply: snapshot(status: status, kind: kind))
        if let screen { await setup.host.bridge.expect(bridge, reply: PaneScreens.read(screen)) }
    }

    static func keyRequests(_ setup: Setup) async -> [String] {
        await setup.host.bridge.executions.map(\.stdinText).filter { $0.contains(#""method":"pane.send_keys""#) }
    }

    static func paneReads(_ setup: Setup) async -> Int {
        await setup.host.bridge.executions.filter { $0.stdinText.contains(#""method":"pane.read""#) }.count
    }

    static func keys(_ list: [String]) -> String {
        let quoted = list.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"id":"purrdr:pane.send_keys","method":"pane.send_keys","params":{"keys":[\#(quoted)],"pane_id":"w1:p6"}}"# + "\n"
    }

    /// 這個聊天有一張等待中、只能到終端機回答的提問(主機讀不懂畫面時送來的 `terminal_only`,或 hook 的選項太多)。
    /// 先輪詢一次(`kind` 的 Agent、狀態 blocked)。回傳的 task 持續訂閱請求,測試結束時取消。
    @discardableResult
    static func openTerminalOnlyQuestion(_ setup: Setup, kind: String = "claude") async throws -> Task<Void, Never> {
        let host = ConversationDenyReasonSendTests.Host(features: ["agent_requests", "agent_questions", "screen_requests"])
        let requests = AgentRequestsModel(host: host)
        setup.model.agentRequests = requests
        let observing = Task { await requests.observe() }
        try await pollWhile(interval: .milliseconds(10)) { !host.subscribed.withLock({ $0 }) }
        let question = HostServiceProtocol.AgentRequest(
            agentRequestId: "q1", kind: .question, paneId: paneID, sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Which?", options: [], multiSelect: false)], terminalOnly: true), source: .screen)
        host.push(.snapshot([question]))
        try await pollWhile(interval: .milliseconds(10)) { !requests.isLive }
        await expectPoll(setup, kind: kind, screen: nil)
        await setup.model.poll()
        return observing
    }
}
