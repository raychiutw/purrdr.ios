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

    @Test("已知支援後重連讀不到能力(nil):卡片仍在、能力不被洗成未知")
    func knownCapabilitiesSurviveAFailedReread() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(features: ["agent_requests", "agent_questions", "deny_reason", "screen_requests"])
        let model = AgentRequestsModel(host: host)
        let first = Task { await model.observe() }
        await Self.waitUntil { host.subscriptions.withLock { $0 } > 0 }
        host.push(.snapshot([try Self.exampleRequest("server.agent-request-opened-screen-permission.json")]))
        await Self.waitUntil { model.isLive }
        host.end()
        await first.value

        host.capabilitiesUnknown.withLock { $0 = true }
        let second = Task { await model.observe() }
        await Self.waitUntil { host.subscriptions.withLock { $0 } > 1 }
        host.push(.snapshot([try Self.exampleRequest("server.agent-request-opened-screen-permission.json")]))
        await Self.waitUntil { model.isLive }

        #expect(model.requestsAdvertised == true)
        #expect(model.supportsQuestions)
        #expect(model.supportsDenyReason)
        #expect(!model.needsScreenRequestsUpdate)
        #expect(model.availability != .unsupported)
        #expect(model.board.cards.contains { $0.resolution == nil })
        second.cancel()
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
        // 留下的是「無法確認」這個結果(不是已回答、也不是消失),畫面文字是請看終端機。
        let resolution = try #require(model.board.cards.first?.resolution)
        #expect(resolution == .unconfirmed)
        #expect(resolution.showsResult)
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
            await Self.waitUntil { model.requestsAdvertised != nil }
            defer { observing.cancel() }
            return model.needsScreenRequestsUpdate
        }

        #expect(await hint(features: ["agent_requests", "agent_questions"]))
        #expect(await hint(features: []))
        #expect(await !hint(features: ["agent_requests", "agent_questions", "screen_requests"]))
        #expect(!AgentRequestsModel(host: AgentRequestsModelTests.FakeAgentRequestHost()).needsScreenRequestsUpdate, "能力還沒讀到時不提示")
        // 連得上但不知道主機宣告了什麼(`hostAdvertises` 回 nil):不提示更新、也不當成不支援而停止重試。
        let unknown = AgentRequestsModelTests.FakeAgentRequestHost(features: [], capabilitiesUnknown: true)
        let model = AgentRequestsModel(host: unknown)
        await model.observe()
        #expect(!model.needsScreenRequestsUpdate)
        #expect(model.requestsAdvertised == nil)
    }

    // MARK: 畫面已變(pane_changed)

    private static func screenPermission(options: [HostServiceProtocol.PermissionOption]) -> HostServiceProtocol.AgentRequest {
        .init(
            agentRequestId: "p1", kind: .permission, paneId: "w1:p6", sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Screen", toolInputJson: "{}", options: options), source: .screen)
    }

    @Test("畫面已變(pane_changed):核准不落成一般失敗,卡片保持開著等主機送新請求")
    func permissionScreenChangedKeepsTheCardOpen() async {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(
            features: ["agent_requests", "screen_requests"], answerError: HostServiceError.paneChanged)
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        await Self.waitUntil { host.subscriptions.withLock { $0 } > 0 }
        host.push(.snapshot([Self.screenPermission(options: [])]))
        await Self.waitUntil { model.isLive }

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(outcome == .screenChanged)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        #expect(model.answerEcho(forPane: "w1:p6") == nil, "沒有送出,不留回音")
        // 主機隨後送來新的請求取代它。
        host.push(.opened(HostServiceProtocol.AgentRequest(
            agentRequestId: "p2", kind: .permission, paneId: "w1:p6", sessionId: "s", openedAt: 2,
            permission: .init(toolName: "Screen", toolInputJson: "{}", options: []), source: .screen)))
        host.push(.closed(id: "p1", outcome: .gone))
        await Self.waitUntil { model.card(forPane: "w1:p6")?.id == "p2" }
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        observing.cancel()
    }

    @Test("畫面已變(pane_changed):提問草稿留著、卡片保持開著")
    func questionScreenChangedKeepsTheCardOpen() async {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(
            features: ["agent_requests", "agent_questions", "screen_requests"], questionError: HostServiceError.paneChanged)
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        await Self.waitUntil { host.subscriptions.withLock { $0 } > 0 }
        host.push(.snapshot([HostServiceProtocol.AgentRequest(
            agentRequestId: "q1", kind: .question, paneId: "w1:p6", sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Which?", options: [.init(label: "A")], multiSelect: false)]), source: .screen)]))
        await Self.waitUntil { model.isLive }

        let outcome = await model.answerQuestion(.answer, answers: [.init(selected: ["A"])], forRequest: "q1")

        #expect(outcome == .screenChanged)
        #expect(model.board.cards.first?.isAwaiting == true)
        observing.cancel()
    }

    // MARK: 能輸入文字的選項(accepts_text)

    private static func textOption(_ index: Int, semantic: HostServiceProtocol.PermissionOptionSemantic = .other) -> HostServiceProtocol.PermissionOption {
        .init(index: index, suggestionJson: "{}", label: "Yes, and tell Claude what to do next", semantic: semantic, acceptsText: true)
    }

    private static func answerOptionText(
        _ text: String, features: [String] = ["agent_requests", "screen_requests", "deny_reason"]
    ) async -> (outcome: AgentRequestsModel.AnswerOutcome, sent: [PermissionChoice], echo: String?) {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(features: features)
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        await waitUntil { host.subscriptions.withLock { $0 } > 0 }
        host.push(.snapshot([screenPermission(options: [textOption(3)])]))
        await waitUntil { model.isLive }
        let outcome = await model.answer(.optionWithText(3, text), forPane: "w1:p6")
        observing.cancel()
        return (outcome, host.answers.withLock { $0.map(\.choice) }, model.answerEcho(forPane: "w1:p6")?.prompt.choice)
    }

    @Test("非拒絕的 accepts_text 選項:選那一項、文字(去頭尾空白)一起送出,回音帶文字")
    func nonDenyOptionCarriesItsText() async {
        let result = await Self.answerOptionText("  先跑測試  ")

        #expect(result.outcome == .sent)
        #expect(result.sent == [.optionWithText(3, "先跑測試")])
        #expect(result.echo?.hasSuffix("先跑測試") == true)
    }

    @Test("accepts_text 選項沒寫文字、或主機不收文字(沒有 deny_reason):只選這一項")
    func optionWithoutTextFallsBackToPlainOption() async {
        #expect(await Self.answerOptionText("   ").sent == [.option(3)])
        #expect(await Self.answerOptionText("先跑測試", features: ["agent_requests", "screen_requests"]).sent == [.option(3)])
    }

    @Test("accepts_text 選項的文字像密碼或金鑰:擋下、什麼都沒送;太長也不送")
    func optionTextGoesThroughSecretDetectionAndLimit() async {
        let secret = await Self.answerOptionText("password=hunter2hunter2")
        guard case .secretDetected = secret.outcome else {
            Issue.record("應該擋下: \(secret.outcome)")
            return
        }
        #expect(secret.sent.isEmpty)

        let long = await Self.answerOptionText(String(repeating: "字", count: AgentRequestsModel.denyReasonCharacterLimit + 1))
        #expect(long.outcome == .reasonTooLong)
        #expect(long.sent.isEmpty)
    }

    @Test("accepts_text 的選項在協定裡沿用同一個 permission.answer:claude_option 加 option_index 與 message")
    func optionTextWireShape() throws {
        let message = HostServiceProtocol.PermissionAnswer(
            requestId: "r", agentRequestId: "a", decision: .claudeOption, optionIndex: 3, message: "先跑測試")
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
        #expect(object["decision"] as? String == "claude_option")
        #expect(object["option_index"] as? Int == 3)
        #expect(object["message"] as? String == "先跑測試")
    }

    @Test("提問的自訂答案(Type something):文字隨答案送出,允許自訂才有輸入欄")
    func screenQuestionCustomText() async {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(features: ["agent_requests", "agent_questions", "screen_requests"])
        let model = AgentRequestsModel(host: host)
        let observing = Task { await model.observe() }
        await Self.waitUntil { host.subscriptions.withLock { $0 } > 0 }
        host.push(.snapshot([HostServiceProtocol.AgentRequest(
            agentRequestId: "q1", kind: .question, paneId: "w1:p6", sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Which?", options: [.init(label: "A")], multiSelect: false)]), source: .screen)]))
        await Self.waitUntil { model.isLive }

        let outcome = await model.answerQuestion(.answer, answers: [.init(text: "都不是,用 C")], forRequest: "q1")

        #expect(outcome == .adopted)
        #expect(host.questionAnswers.withLock { $0.first?.answers } == [.init(text: "都不是,用 C")])
        observing.cancel()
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
