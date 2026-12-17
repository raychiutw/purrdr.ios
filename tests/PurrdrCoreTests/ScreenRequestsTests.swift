import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 沒有 hook 時主機判讀畫面的請求(purrdr.host#346、spec #1401、ADR-0037):app 只讀結構化欄位,
/// 選項的語意由主機標好,app 不比對 Agent 文字、也不讀畫面。測試只餵協定形狀的欄位。
@Suite("畫面來源的請求", .timeLimit(.minutes(1)))
@MainActor
struct ScreenRequestsTests {
    private static func protocolFile(_ path: String) -> Data {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/\(path)")
        return (try? Data(contentsOf: url)) ?? Data()
    }

    /// 協定範例:`agent_request.opened` 訊息裡的請求。
    private static func exampleRequest(_ name: String) throws -> HostServiceProtocol.AgentRequest {
        let object = try #require(try JSONSerialization.jsonObject(with: protocolFile("examples/\(name)")) as? [String: Any])
        let request = try JSONSerialization.data(withJSONObject: try #require(object["agent_request"]))
        return try JSONDecoder().decode(HostServiceProtocol.AgentRequest.self, from: request)
    }

    // MARK: 核准卡的選項

    @Test("畫面來源的核准:固定的「允許一次」「拒絕」之外只列被記住的與其他選項,標題用主機給的 label")
    func screenPermissionListsOnlyTheExtraOptions() throws {
        let request = try Self.exampleRequest("server.agent-request-opened-screen-permission.json")
        let permission = try #require(request.permission)

        #expect(request.source == .screen)
        let extras = permission.extraOptions(source: request.source)
        #expect(extras.map(\.index) == [1])
        #expect(extras.map(ApprovalText.optionTitle) == ["Yes, and don't ask again for ls commands"])
    }

    @Test("hook 來源的核准:選項照舊全部列出(Claude 的建議),沒有 label 時退回建議內容的標題")
    func hookPermissionKeepsEveryOption() {
        let options = [
            HostServiceProtocol.PermissionOption(index: 0, suggestionJson: #"{"type":"setMode","mode":"acceptEdits"}"#),
            HostServiceProtocol.PermissionOption(index: 1, suggestionJson: "{}"),
        ]
        let content = HostServiceProtocol.PermissionContent(toolName: "Edit", toolInputJson: "{}", options: options)

        #expect(content.extraOptions(source: nil).map(\.index) == [0, 1])
        #expect(content.extraOptions(source: .hook).map(\.index) == [0, 1])
        #expect(ApprovalText.optionTitle(options[0]) == "Switch to acceptEdits mode")
    }

    @Test("共用案例:每個案例的選項,app 列出的就是主機標的語意之外的那幾個", arguments: SharedScreenCase.all)
    func sharedCasesExtraOptions(_ item: SharedScreenCase) throws {
        guard item.kind == "permission" else { return }
        let options = item.options.enumerated().map { index, option in
            HostServiceProtocol.PermissionOption(
                index: index, suggestionJson: "{}", label: option.label, semantic: option.semantic, persistent: option.persistent,
                acceptsText: option.acceptsText)
        }
        let content = HostServiceProtocol.PermissionContent(toolName: "x", toolInputJson: "{}", options: options)

        let shown = content.extraOptions(source: .screen).map(\.index)

        let firstAllow = item.options.firstIndex { $0.semantic == .allow && !$0.persistent }
        let firstDeny = item.options.firstIndex { $0.semantic == .deny && !$0.persistent }
        let expected = item.options.indices.filter { $0 != firstAllow && $0 != firstDeny }
        #expect(shown == expected)
    }

    // MARK: 回答的結果

    @Test("permission.answer.result 的 timed_out 帶進回條")
    func timedOutReachesTheReceipt() throws {
        let example = try #require(try JSONSerialization.jsonObject(with: Self.protocolFile("examples/server.permission-answer-result-screen.json")) as? [String: Any])
        #expect(example["outcome"] as? String == "timed_out")
        let result = try JSONDecoder().decode(HostServiceProtocol.PermissionAnswerResult.self, from: Self.protocolFile("examples/server.permission-answer-result-screen.json"))

        #expect(PermissionAnswerReceipt(result: result).timedOut)
        #expect(!PermissionAnswerReceipt(result: .init(requestId: "r", agentRequestId: "a", outcome: .delivered)).timedOut)
        #expect(!PermissionAnswerReceipt(result: .init(requestId: "r", agentRequestId: "a")).timedOut)
    }

    @Test("核准逾時(主機的期限到了):卡片留下「請到終端機確認」,不自動重送")
    func permissionTimeoutKeepsAnUnconfirmedCard() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(features: ["agent_requests", "screen_requests"])
        host.timedOut.withLock { $0 = true }
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        await Self.waitUntil { host.subscriptions.withLock { $0 } > 0 }
        host.push(.snapshot([try Self.exampleRequest("server.agent-request-opened-screen-permission.json")]))
        await Self.waitUntil { model.isLive }

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(outcome == .timedOut)
        #expect(model.board.cards.first?.resolution == .unconfirmed)
        #expect(model.answerEcho(forPane: "w1:p6") == nil)
        #expect(host.answers.withLock { $0.count } == 1)
        observing.cancel()
    }

    @Test("提問逾時(timed_out):同樣是無法確認,留下說明")
    func questionTimeoutIsUnconfirmed() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(
            features: ["agent_requests", "agent_questions", "screen_requests"], questionOutcome: .timedOut)
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        await Self.waitUntil { host.subscriptions.withLock { $0 } > 0 }
        let question = HostServiceProtocol.AgentRequest(
            agentRequestId: "q1", kind: .question, paneId: "w1:p6", sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Which?", options: [.init(label: "A"), .init(label: "B")], multiSelect: false)]),
            source: .screen)
        host.push(.snapshot([question]))
        await Self.waitUntil { model.isLive }

        let outcome = await model.answerQuestion(.answer, answers: [.init(selected: ["A"])], forRequest: "q1")

        #expect(outcome == .unconfirmed(leftoverInput: false))
        #expect(model.board.cards.first?.resolution == .unconfirmed)
        observing.cancel()
    }

    // MARK: 看不懂與舊主機

    @Test("主機看不懂畫面(畫面來源的提問帶 terminal_only):記一個判讀類別,hook 來源的不算")
    func unreadableScreenIsAnUnknownInterpretation() {
        func question(source: HostServiceProtocol.AgentRequestSource?, terminalOnly: Bool?) -> HostServiceProtocol.AgentRequest {
            HostServiceProtocol.AgentRequest(
                agentRequestId: "q", kind: .question, paneId: "w1:p6", sessionId: "s", openedAt: 1,
                question: .init(questions: [.init(question: "?", options: [], multiSelect: false)], terminalOnly: terminalOnly), source: source)
        }

        #expect(UnknownInterpretation.kinds(in: [question(source: .screen, terminalOnly: true)]) == [.screenRequest])
        #expect(UnknownInterpretation.kinds(in: [question(source: .screen, terminalOnly: nil)]).isEmpty)
        #expect(UnknownInterpretation.kinds(in: [question(source: nil, terminalOnly: true)]).isEmpty)
        #expect(UnknownInterpretation.kinds(in: [question(source: .hook, terminalOnly: true)]).isEmpty)
    }

    @Test("診斷只記類別與 Agent 種類,同一次對話同類只記一次")
    func unknownScreenRequestIsReportedOnce() async {
        let sink = PushTestFailureDiagnosticsTests.MemorySink()
        let events = DiagnosticEvents(sink: sink, isEnabled: { true }, console: { _ in })
        let reporter = UnknownInterpretationReporter()
        let request = HostServiceProtocol.AgentRequest(
            agentRequestId: "q", kind: .question, paneId: "w1:p6", sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "SECRET-QUESTION-TEXT", options: [], multiSelect: false)], terminalOnly: true),
            source: .screen)

        reporter.note(requests: [request], agent: "claude", to: events)
        reporter.note(requests: [request], agent: "claude", to: events)
        await events.flush()

        #expect(sink.records.count == 1)
        #expect(sink.records.first?.reason == "screen_request:claude")
        #expect(sink.lines.first?.contains("SECRET-QUESTION-TEXT") == false)
    }

    @Test("主機沒宣告 screen_requests:能力已知時提示更新主機服務,不退回讀畫面;宣告了就不提示")
    func oldHostGetsAnUpdateHint() async {
        func hint(features: [String]) async -> Bool {
            let host = AgentRequestsModelTests.FakeAgentRequestHost(features: features)
            let model = AgentRequestsModel(host: host)
            let observing = Task { await model.observe() }
            await Self.waitUntil { model.features != nil }
            defer { observing.cancel() }
            return model.needsScreenRequestsUpdate
        }

        #expect(await hint(features: ["agent_requests", "agent_questions"]))
        #expect(await hint(features: []))
        #expect(await !hint(features: ["agent_requests", "agent_questions", "screen_requests"]))
        #expect(!AgentRequestsModel(host: AgentRequestsModelTests.FakeAgentRequestHost()).needsScreenRequestsUpdate, "能力還沒讀到時不提示")
    }

    private static func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// 共用案例 screen-prompt-cases.json 裡 app 看得到的部分:請求種類與每個選項的語意(畫面文字不在這裡用)。
struct SharedScreenCase: Sendable, CustomTestStringConvertible {
    struct Option: Sendable {
        var label: String
        var semantic: HostServiceProtocol.PermissionOptionSemantic
        var persistent: Bool
        var acceptsText: Bool?
    }

    var name: String
    var kind: String
    var options: [Option]
    var testDescription: String { name }

    static let all: [SharedScreenCase] = {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/screen-prompt-cases.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["cases"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let name = item["name"] as? String, let expected = item["expected"] as? [String: Any],
                  let kind = expected["kind"] as? String else { return nil }
            let options = (expected["options"] as? [[String: Any]] ?? []).map {
                Option(
                    label: $0["label"] as? String ?? "",
                    semantic: HostServiceProtocol.PermissionOptionSemantic(rawValue: $0["semantic"] as? String ?? "other") ?? .other,
                    persistent: $0["persistent"] as? Bool ?? false, acceptsText: $0["accepts_text"] as? Bool)
            }
            return SharedScreenCase(name: name, kind: kind, options: options)
        }
    }()
}
