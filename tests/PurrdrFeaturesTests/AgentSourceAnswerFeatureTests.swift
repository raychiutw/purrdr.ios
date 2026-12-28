import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 來源聊天在等回答時畫面該說什麼(#1606):能答就等題目、不能答就請使用者到那個工具回答;herdr 照舊。
@MainActor
@Suite("其他對話來源:聊天在等回答")
struct AgentSourceAnswerFeatureTests {
    typealias ReferenceHost = ConversationHostReferenceTests.ReferenceHost
    typealias Host = ConversationDenyReasonSendTests.Host

    private nonisolated static let paneID = "n:chat-1"

    private static func chat(_ capabilities: Set<ConversationCapability>, status: AgentStatus, source: Bool = true) -> Agent {
        Agent(
            paneID: paneID, workspaceID: nil, kind: "claude", status: status, userTitle: "Seeds", conversationReference: "ref-1",
            source: source ? ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities) : nil)
    }

    private static func request(options: [HostServiceProtocol.PermissionOption]) -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: "a", kind: .permission, paneId: paneID, sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: "{}", options: options), source: .agentSource)
    }

    private static func model(
        _ agent: Agent, pending: [HostServiceProtocol.AgentRequest], readOnly: Bool = false
    ) async throws -> (model: ConversationModel, host: Host, task: Task<Void, Never>) {
        let fake = FakeHostConnection()
        await fake.setReadOnlyDevice(readOnly)
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        let page = HostServiceProtocol.ConversationPage(reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let host = ReferenceHost(base: fake, openPages: [page])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: paneID, knownSessionID: nil,
            cache: InMemoryConversationCache(), clock: TestClock().clock)
        let answerHost = Host()
        let requests = AgentRequestsModel(host: answerHost)
        model.agentRequests = requests
        let task = Task { await requests.observe() }
        try await pollWhile(interval: .milliseconds(10)) { !answerHost.subscribed.withLock({ $0 }) }
        answerHost.push(.snapshot(pending))
        try await pollWhile(interval: .milliseconds(10)) { !requests.isLive }
        await model.poll()
        return (model, answerHost, task)
    }

    struct Case: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var capabilities: Set<ConversationCapability>
        var status: AgentStatus = .blocked
        var hasRequest = false
        var source = true
        var atSource: String?
        var reading = false
    }

    nonisolated static let cases: [Case] = [
        .init(testDescription: "卡住、不能答:到那個工具回答", capabilities: [.read, .send], atSource: "Nimbus"),
        .init(testDescription: "收回能力、卡片還在:到那個工具回答", capabilities: [.read, .send], hasRequest: true, atSource: "Nimbus"),
        .init(testDescription: "能答、請求還沒到:讀取中", capabilities: [.read, .answer], reading: true),
        .init(testDescription: "能答、請求到了", capabilities: [.read, .answer], hasRequest: true),
        .init(testDescription: "沒卡住、不能答:什麼都不說", capabilities: [.read], status: .working),
        .init(testDescription: "來源斷線:不說", capabilities: [], status: .unknown),
        .init(testDescription: "herdr 照舊", capabilities: [], source: false),
    ]

    @Test("提示", arguments: cases)
    func table(_ row: Case) async throws {
        let setup = try await Self.model(
            Self.chat(row.capabilities, status: row.status, source: row.source),
            pending: row.hasRequest ? [Self.request(options: [])] : [])
        defer { setup.task.cancel() }

        #expect(setup.model.answerAtSourceName == row.atSource)
        #expect(setup.model.isReadingSourceRequest == row.reading)
    }

    struct PlaceholderCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var options: [HostServiceProtocol.PermissionOption]
        var source = true
        var kind: ComposerPlaceholderKind
    }

    nonisolated static let placeholderCases: [PlaceholderCase] = [
        .init(testDescription: "來源的拒絕選項能附文字:送出的文字就是理由",
              options: [.init(index: 0, suggestionJson: "{}", label: "Deny", semantic: .deny, acceptsText: true)], kind: .tellAgent),
        .init(testDescription: "來源沒有能附文字的拒絕選項:文字只會當一般訊息",
              options: [.init(index: 0, suggestionJson: "{}", label: "Allow", semantic: .allow),
                        .init(index: 1, suggestionJson: "{}", label: "Stop", semantic: .other)], kind: .message),
        .init(testDescription: "herdr 照舊", options: [], source: false, kind: .tellAgent),
    ]

    @Test("等核准時輸入框的提示要和送出後的作用一致", arguments: placeholderCases)
    func placeholder(_ row: PlaceholderCase) async throws {
        let setup = try await Self.model(
            Self.chat([.read, .send, .answer], status: .blocked, source: row.source), pending: [Self.request(options: row.options)])
        defer { setup.task.cancel() }

        #expect(setup.model.placeholderKind == row.kind)

        setup.model.cancelDenyReason()
        #expect(setup.model.placeholderKind == (row.source ? .message : row.kind), "改成一般訊息送出後,來源的聊天不再提示文字會當成回答")
    }

    @Test("群組聊天等核准時,文字會當成拒絕理由就不說會貼到群組;改成一般訊息後才說")
    func denyReasonIsNotAGroupPost() async throws {
        let options = [HostServiceProtocol.PermissionOption(index: 0, suggestionJson: "{}", label: "Deny", semantic: .deny, acceptsText: true)]
        let setup = try await Self.model(
            Self.chat([.read, .postToGroup, .answer], status: .blocked), pending: [Self.request(options: options)])
        defer { setup.task.cancel() }

        #expect(setup.model.groupPost == nil)
        #expect(setup.model.placeholderKind == .tellAgent)

        setup.model.cancelDenyReason()
        #expect(setup.model.groupPost == GroupPost(name: nil))
    }

    struct TerminalCase: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var capabilities: Set<ConversationCapability>
        var status: AgentStatus = .blocked
        var hasRequest = false
        var source = true
        var readOnly = false
        var prompt: ConversationModel.TerminalPrompt?
        var hasContent = false
    }

    nonisolated static let terminalCases: [TerminalCase] = [
        .init(testDescription: "能答、請求到了:開卡片", capabilities: [.terminal, .answer], hasRequest: true,
              prompt: .card, hasContent: true),
        .init(testDescription: "能答、請求還沒到:開卡片(讀取中)", capabilities: [.terminal, .answer],
              prompt: .card, hasContent: true),
        .init(testDescription: "不能答:就在這個終端機回答", capabilities: [.terminal], prompt: .answerInTerminal),
        .init(testDescription: "收回能力、卡片還在:就在這個終端機回答", capabilities: [.terminal], hasRequest: true,
              prompt: .answerInTerminal, hasContent: true),
        .init(testDescription: "唯讀裝置:到主機回答", capabilities: [.terminal, .answer], readOnly: true, prompt: .answerOnHost),
        .init(testDescription: "沒卡住:不說", capabilities: [.terminal], status: .working),
        .init(testDescription: "herdr 的 Pane 終端機照舊", capabilities: [], source: false),
    ]

    @Test("來源終端機開著時的提示", arguments: terminalCases)
    func terminalPrompt(_ row: TerminalCase) async throws {
        let setup = try await Self.model(
            Self.chat(row.capabilities, status: row.status, source: row.source),
            pending: row.hasRequest ? [Self.request(options: [])] : [], readOnly: row.readOnly)
        defer { setup.task.cancel() }

        #expect(setup.model.terminalPrompt == row.prompt)
        #expect(setup.model.hasNeedsYouContent == row.hasContent)
    }

    @Test("收回回答能力:輸入列不再當拒絕理由")
    func noReasonWithoutAnswer() async throws {
        let deny = HostServiceProtocol.PermissionOption(index: 0, suggestionJson: "{}", label: "No", semantic: .deny, acceptsText: true)
        let able = try await Self.model(Self.chat([.read, .send, .answer], status: .blocked), pending: [Self.request(options: [deny])])
        let unable = try await Self.model(Self.chat([.read, .send], status: .blocked), pending: [Self.request(options: [deny])])
        defer {
            able.task.cancel()
            unable.task.cancel()
        }

        #expect(able.model.sendsAsDenyReason)
        #expect(!unable.model.sendsAsDenyReason)
    }

    @Test("理由結果不明:來源聊天請使用者到那個工具看")
    func unconfirmedReasonNamesTheSource() async throws {
        let deny = HostServiceProtocol.PermissionOption(index: 0, suggestionJson: "{}", label: "No", semantic: .deny, acceptsText: true)
        let fixture = try await Self.model(Self.chat([.read, .send, .answer], status: .blocked), pending: [Self.request(options: [deny])])
        defer { fixture.task.cancel() }
        fixture.host.answerError.withLock { $0 = HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost) }
        fixture.model.draft = "use rg"

        await fixture.model.send()

        #expect(fixture.model.notice == .denyReasonUnconfirmedAtSource("Nimbus"))
    }
}
