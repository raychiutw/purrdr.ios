import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import PurrdrHTTPS
import Synchronization
import Testing

/// 手機核准的連線層(host#129):訂閱請求、回答權限。以腳本化的內存主機服務驗證。
@Suite("HTTPS Agent 請求與手機核准", .timeLimit(.minutes(1)))
struct HTTPSAgentRequestsTests {
    private static let pendingJSON = """
    {"agent_request_id":"a1","kind":"permission","pane_id":"w1:p6","session_id":"s","opened_at":1,\
    "permission":{"tool_name":"Bash","tool_input_json":"{}","options":[{"index":0,"suggestion_json":"{}"}]}}
    """

    private static func start(
        features: [String]? = ["agent_requests"], readOnly: Bool = false, pending: String = pendingJSON, answerError: String? = nil,
        questionResult: String = #"{"outcome":"adopted"}"#, messageDelivered: Bool? = nil
    ) -> (connection: HTTPSHostConnection, socket: RequestSocket) {
        let socket = RequestSocket(features: features, readOnly: readOnly, pending: pending, answerError: answerError, questionResult: questionResult, messageDelivered: messageDelivered)
        return (HTTPSHostConnection(transport: socket, deviceToken: { "token-ok" }), socket)
    }

    private static func next(_ iterator: inout AsyncThrowingStream<AgentRequestUpdate, any Error>.AsyncIterator) async throws -> AgentRequestUpdate {
        let update = try await iterator.next()
        return try #require(update)
    }

    @Test("訂閱:第一項是目前待答的請求,之後是推送的開啟與結束")
    func subscribeYieldsSnapshotThenPushes() async throws {
        let (connection, socket) = Self.start()
        var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()

        guard case .snapshot(let pending) = try await Self.next(&updates) else {
            Issue.record("第一項不是 snapshot")
            return
        }
        #expect(pending.map(\.agentRequestId) == ["a1"])
        #expect(pending.first?.permission?.toolName == "Bash")

        let secondRequest = Self.pendingJSON.replacingOccurrences(of: "a1", with: "a2")
        await socket.push("{\"type\":\"agent_request.opened\",\"agent_request\":\(secondRequest)}")
        guard case .opened(let opened) = try await Self.next(&updates) else {
            Issue.record("不是 opened")
            return
        }
        #expect(opened.agentRequestId == "a2")

        await socket.push(#"{"type":"agent_request.closed","agent_request_id":"a2","outcome":"answered_on_terminal"}"#)
        let closed = try await Self.next(&updates)
        #expect(closed == .closed(id: "a2", outcome: .answeredOnTerminal))
    }

    @Test("主機有 agent_questions:訂閱帶 kinds permission 與 question")
    func subscribeAsksForQuestionsWhenSupported() async throws {
        let (connection, socket) = Self.start(features: ["agent_requests", "agent_questions"])

        _ = try await connection.subscribeToAgentRequests()

        let sent = try #require(socket.messages(ofType: "agent_requests.subscribe").first)
        #expect(sent["kinds"] as? [String] == ["permission", "question"])
        #expect((sent["stream_id"] as? String)?.isEmpty == false)
    }

    @Test("主機沒有 agent_questions:不帶 kinds(舊主機也認得)")
    func subscribeWithoutQuestionSupportOmitsKinds() async throws {
        let (connection, socket) = Self.start()

        _ = try await connection.subscribeToAgentRequests()

        let sent = try #require(socket.messages(ofType: "agent_requests.subscribe").first)
        #expect(sent["kinds"] == nil)
    }

    @Test("回答提問:整組答案依協定送 question.answer,結果帶回採用")
    func answerQuestionSendsAnswersAndReturnsOutcome() async throws {
        let (connection, socket) = Self.start(questionResult: #"{"outcome":"adopted"}"#)

        let result = try await connection.answerQuestion(
            agentRequestID: "q1", action: .answer,
            answers: [.init(selected: ["Apple", "Cherry"], text: "dragon fruit"), .init(selected: ["Tea"])], note: nil)

        let sent = try #require(socket.messages(ofType: "question.answer").first)
        #expect(sent["agent_request_id"] as? String == "q1")
        #expect(sent["action"] as? String == "answer")
        let answers = try #require(sent["answers"] as? [[String: Any]])
        #expect(answers.count == 2)
        #expect(answers[0]["selected"] as? [String] == ["Apple", "Cherry"])
        #expect(answers[0]["text"] as? String == "dragon fruit")
        #expect(answers[1]["selected"] as? [String] == ["Tea"])
        #expect(sent["note"] == nil)
        #expect(result.outcome == .adopted)
    }

    @Test("回答提問:先討論帶說明;答案在電腦上被別處答掉時帶回實際答案;未確認帶殘留輸入")
    func answerQuestionDiscussAndOutcomes() async throws {
        let (discussConnection, discussSocket) = Self.start(questionResult: #"{"outcome":"adopted"}"#)
        _ = try await discussConnection.answerQuestion(agentRequestID: "q1", action: .discuss, answers: [.init(selected: ["Apple"])], note: "先聊聊")
        let sent = try #require(discussSocket.messages(ofType: "question.answer").first)
        #expect(sent["action"] as? String == "discuss")
        #expect(sent["note"] as? String == "先聊聊")

        let (elsewhereConnection, _) = Self.start(
            questionResult: #"{"outcome":"answered_elsewhere","actual_answers":[{"question":"Which fruits?","answer":"Banana"}]}"#)
        let elsewhere = try await elsewhereConnection.answerQuestion(agentRequestID: "q1", action: .answer, answers: [], note: nil)
        #expect(elsewhere.outcome == .answeredElsewhere)
        #expect(elsewhere.actualAnswers == [.init(question: "Which fruits?", answer: "Banana")])

        let (leftoverConnection, _) = Self.start(questionResult: #"{"outcome":"unconfirmed","leftover_input":true}"#)
        let leftover = try await leftoverConnection.answerQuestion(agentRequestID: "q1", action: .cancel, answers: [], note: nil)
        #expect(leftover.outcome == .unconfirmed)
        #expect(leftover.leftoverInput == true)
    }

    @Test("回答提問時請求已結束(agent_request_unknown):丟 gone;唯讀裝置:丟 readOnlyDevice")
    func answerQuestionErrors() async throws {
        let (goneConnection, _) = Self.start(answerError: "agent_request_unknown")
        await #expect(throws: AgentRequestError.gone) {
            _ = try await goneConnection.answerQuestion(agentRequestID: "q1", action: .answer, answers: [], note: nil)
        }
        let (readOnlyConnection, _) = Self.start(answerError: "read_only_device")
        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await readOnlyConnection.answerQuestion(agentRequestID: "q1", action: .answer, answers: [], note: nil)
        }
    }

    @Test("主機服務沒宣告 agent_requests:丟需要更新,不送訂閱(不退回 SSH)")
    func subscribeWithoutCapabilityRequiresUpdate() async throws {
        let (connection, socket) = Self.start(features: nil)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.agentRequests, installedVersion: "0.19.0")) {
            _ = try await connection.subscribeToAgentRequests()
        }
        #expect(socket.messages(ofType: "agent_requests.subscribe").isEmpty)
    }

    @Test("不再讀時關閉訂閱")
    func cancellingUnsubscribes() async throws {
        let (connection, socket) = Self.start()
        let reader = Task {
            var updates = try await connection.subscribeToAgentRequests().makeAsyncIterator()
            _ = try await updates.next()
            try await suspendUntilCancelled()
        }
        await pollWhile(limit: .seconds(5)) { socket.messages(ofType: "agent_requests.subscribe").isEmpty }
        try await Task.sleep(for: .milliseconds(200))

        reader.cancel()
        await pollWhile(limit: .seconds(5)) { socket.messages(ofType: "agent_requests.unsubscribe").isEmpty }

        #expect(socket.messages(ofType: "agent_requests.unsubscribe").count == 1)
    }

    @Test("回答:允許一次、拒絕、Claude 的選項各送對應的 permission.answer", arguments: [
        (PermissionChoice.allowOnce, "allow_once", nil as Int?),
        (.deny, "deny", nil),
        (.option(2), "claude_option", 2),
    ])
    func answerSendsDecision(choice: PermissionChoice, decision: String, optionIndex: Int?) async throws {
        let (connection, socket) = Self.start()

        _ = try await connection.answerPermission(agentRequestID: "a1", choice: choice)

        let sent = try #require(socket.messages(ofType: "permission.answer").first)
        #expect(sent["agent_request_id"] as? String == "a1")
        #expect(sent["decision"] as? String == decision)
        #expect(sent["option_index"] as? Int == optionIndex)
    }

    @Test("拒絕並說明:decision 是 deny、message 照收到的理由送(去空白由 model 負責);一般拒絕不帶 message")
    func denyWithReasonSendsMessage() async throws {
        let (connection, socket) = Self.start()

        _ = try await connection.answerPermission(agentRequestID: "a1", choice: .denyWithReason("改用 rg"))
        _ = try await connection.answerPermission(agentRequestID: "a2", choice: .denyWithReason("  "))
        _ = try await connection.answerPermission(agentRequestID: "a3", choice: .deny)

        let sent = socket.messages(ofType: "permission.answer")
        #expect(sent.count == 3)
        #expect(sent[0]["decision"] as? String == "deny")
        #expect(sent[0]["message"] as? String == "改用 rg")
        #expect(sent[1]["message"] as? String == "  ")
        #expect(sent[2]["message"] == nil)
    }

    @Test("message_delivered 帶進回條:false 是理由沒送到,沒有欄位是 nil")
    func messageDeliveredReachesReceipt() async throws {
        let (notDelivered, _) = Self.start(messageDelivered: false)
        let (delivered, _) = Self.start(messageDelivered: true)
        let (absent, _) = Self.start()

        #expect(try await notDelivered.answerPermission(agentRequestID: "a1", choice: .denyWithReason("x")).reasonDelivered == false)
        #expect(try await delivered.answerPermission(agentRequestID: "a1", choice: .denyWithReason("x")).reasonDelivered == true)
        #expect(try await absent.answerPermission(agentRequestID: "a1", choice: .denyWithReason("x")).reasonDelivered == nil)
    }

    /// Antigravity 的 `run_command` 請求(purrdr.host#207):`options` 一律空,工具參數是 agy 的 `CommandLine`。
    private static let antigravityPending = """
    {"agent_request_id":"agy1","kind":"permission","pane_id":"w2:p1","session_id":"s","opened_at":1,\
    "permission":{"tool_name":"run_command","tool_input_json":"{\\"CommandLine\\":\\"echo hello-probe\\",\\"WaitMsBeforeAsync\\":5000}","options":[]}}
    """

    @MainActor
    @Test("Antigravity run_command 請求走完核准卡:預覽是指令、沒有 Claude 選項;允許一次、拒絕、拒絕並說明送對應欄位(#970)")
    func antigravityRunCommandApprovalEndToEnd() async throws {
        let (connection, socket) = Self.start(
            features: ["agent_requests", "deny_reason", "antigravity_approval"], pending: Self.antigravityPending)
        let model = AgentRequestsModel(host: connection)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await pollWhile(interval: .milliseconds(10)) { !model.isLive }
        #expect(model.isLive)

        let card = try #require(model.card(forPane: "w2:p1"))
        let permission = try #require(card.request.permission)
        #expect(permission.toolName == "run_command")
        #expect(permission.options.isEmpty)
        #expect(ApprovalText.inputPreview(permission.toolInputJson) == "echo hello-probe")
        #expect(model.supportsDenyReason)

        #expect(await model.answer(.denyWithReason("改用 ls"), forPane: "w2:p1") == .sent)
        let sent = socket.messages(ofType: "permission.answer")
        #expect(sent.count == 1)
        #expect(sent[0]["agent_request_id"] as? String == "agy1")
        #expect(sent[0]["decision"] as? String == "deny")
        #expect(sent[0]["message"] as? String == "改用 ls")
        #expect(sent[0]["option_index"] == nil)
    }

    @Test("Antigravity 請求直接回答:允許一次是 allow_once、拒絕是 deny 且不帶 message,都沒有 option_index")
    func antigravityPlainAnswers() async throws {
        let (connection, socket) = Self.start(pending: Self.antigravityPending)
        _ = try await connection.answerPermission(agentRequestID: "agy1", choice: .allowOnce)
        _ = try await connection.answerPermission(agentRequestID: "agy1", choice: .deny)
        let sent = socket.messages(ofType: "permission.answer")
        #expect(sent.map { $0["decision"] as? String } == ["allow_once", "deny"])
        #expect(sent.allSatisfy { $0["option_index"] == nil && $0["message"] == nil })
    }

    // MARK: - Codex(purrdr.host#211、#252:範例取自主機專案同步來的 examples)

    /// 同步來的範例是整則 `agent_request.opened`;取出 `agent_request` 當待答清單的一項。
    private static func codexPending(_ name: String) throws -> String {
        let message = try JSONSerialization.jsonObject(with: HostServiceProtocolExampleTests.example(name)) as? [String: Any]
        let request = try #require(message?["agent_request"])
        return String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
    }

    @MainActor
    @Test("Codex 核准(主機範例):Bash 工具、可解出指令與工作資料夾、選項一律空、有 pane 與 session")
    func codexPermissionFromHostExample() async throws {
        let pending = try Self.codexPending("server.agent-request-opened-codex-permission.json")
        let (connection, _) = Self.start(features: ["agent_requests", "deny_reason", "codex_approval"], pending: pending)
        let model = AgentRequestsModel(host: connection)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await pollWhile(interval: .milliseconds(10)) { !model.isLive }

        let card = try #require(model.card(forPane: "w1:p1"))
        #expect(card.request.kind == .permission)
        #expect(!card.request.sessionId.isEmpty)
        let permission = try #require(card.request.permission)
        #expect(permission.toolName == "Bash")
        #expect(permission.options.isEmpty)
        #expect(ApprovalText.preview(toolName: permission.toolName, toolInputJSON: permission.toolInputJson) == "/bin/zsh -lc 'echo hello'")
        #expect(ApprovalText.workingFolder(permission.toolInputJson) == "/tmp/codex-fixture-work")
    }

    @MainActor
    @Test("Codex 提問(主機範例):不顯示討論、沒有 terminal_only、單選、選項有描述、沒有預覽")
    func codexQuestionFromHostExample() async throws {
        let pending = try Self.codexPending("server.agent-request-opened-codex-question.json")
        let (connection, _) = Self.start(features: ["agent_requests", "agent_questions", "codex_approval"], pending: pending)
        let model = AgentRequestsModel(host: connection)
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        await pollWhile(interval: .milliseconds(10)) { !model.isLive }

        let card = try #require(model.awaitingQuestionCard(forPane: "w1:p1"))
        let content = try #require(card.request.question)
        #expect(content.discussAvailable == false)
        #expect(content.terminalOnly == nil)
        // 主機範例有兩題:第一題省略 allow_other(可自訂),第二題 allow_other:false(不可自訂)。
        #expect(content.questions.count == 2)
        #expect(content.questions[0].allowOther == nil)
        #expect(content.questions[1].allowOther == false)
        #expect(content.questions[1].options.map(\.label) == ["Yes", "No"])
        let question = content.questions[0]
        #expect(question.multiSelect == false)
        #expect(question.options.map(\.label) == ["Red", "Blue"])
        #expect(question.options.map(\.description) == ["Choose red.", "Choose blue."])
        #expect(question.options.allSatisfy { $0.preview == nil })
        #expect(model.questionCardModel(forRequest: card.id)?.offersDiscuss == false)
    }

    @Test("拒絕理由過長(主機回 invalid_message):丟 reasonRejected;沒帶理由的拒絕不當成理由問題")
    func overlongDenyReasonIsRejected() async throws {
        let (connection, _) = Self.start(answerError: "invalid_message")

        await #expect(throws: AgentRequestError.reasonRejected) {
            _ = try await connection.answerPermission(agentRequestID: "a1", choice: .denyWithReason(String(repeating: "長", count: 2_001)))
        }
        do {
            _ = try await connection.answerPermission(agentRequestID: "a1", choice: .deny)
            Issue.record("沒帶理由的拒絕收到 invalid_message 應該丟錯")
        } catch let error as AgentRequestError {
            Issue.record("不該是理由問題:\(error)")
        } catch {
            // 其他錯誤照舊
        }
    }

    @Test("回答時請求已結束(agent_request_unknown):丟 gone")
    func answerAfterClosedIsGone() async throws {
        let (connection, _) = Self.start(answerError: "agent_request_unknown")

        await #expect(throws: AgentRequestError.gone) {
            _ = try await connection.answerPermission(agentRequestID: "a1", choice: .allowOnce)
        }
    }

    @Test("只能在終端機回答(agent_request_terminal_only):權限與提問都丟 terminalOnly,不是 gone")
    func answerTerminalOnlyThrowsTerminalOnly() async throws {
        let (permissionConnection, _) = Self.start(answerError: "agent_request_terminal_only")
        await #expect(throws: AgentRequestError.terminalOnly) {
            _ = try await permissionConnection.answerPermission(agentRequestID: "a1", choice: .allowOnce)
        }
        let (questionConnection, _) = Self.start(answerError: "agent_request_terminal_only")
        await #expect(throws: AgentRequestError.terminalOnly) {
            _ = try await questionConnection.answerQuestion(agentRequestID: "q1", action: .answer, answers: [], note: nil)
        }
    }

    @Test("唯讀裝置回答被拒:丟 readOnlyDevice")
    func answerReadOnlyRejected() async throws {
        let (connection, _) = Self.start(answerError: "read_only_device")

        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await connection.answerPermission(agentRequestID: "a1", choice: .deny)
        }
    }

    @Test("hostFeatures 回報 welcome.features;舊版沒有就是空")
    func hostFeaturesReportsWelcome() async throws {
        let (withFeatures, _) = Self.start(features: ["agent_requests", "agent_questions"])
        let (without, _) = Self.start(features: nil)

        #expect(try await withFeatures.hostFeatures() == ["agent_requests", "agent_questions"])
        #expect(try await without.hostFeatures() == [])
    }
}

/// 照協定回應的內存主機服務:`hello` 回 welcome、訂閱回待答清單、回答回成功或指定錯誤;`push` 送出主機主動推送(補上訂閱的 stream_id)。
private final class RequestSocket: HostServiceTransport, WebSocketSession {
    private let features: [String]?
    private let readOnly: Bool
    private let pending: String
    private let answerError: String?
    private let questionResult: String
    private let messageDelivered: Bool?
    private let recorded = Mutex<[String]>([])
    private let streamID = Mutex<String?>(nil)
    private let mailbox = RequestMailbox()

    init(features: [String]?, readOnly: Bool, pending: String, answerError: String?, questionResult: String, messageDelivered: Bool? = nil) {
        self.questionResult = questionResult
        self.messageDelivered = messageDelivered
        self.features = features
        self.readOnly = readOnly
        self.pending = pending
        self.answerError = answerError
    }

    func messages(ofType type: String) -> [[String: Any]] {
        recorded.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { $0["type"] as? String == type }
    }

    func push(_ json: String) async {
        guard var object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return }
        object["stream_id"] = streamID.withLock { $0 }
        if let data = try? JSONSerialization.data(withJSONObject: object) { await mailbox.put(String(decoding: data, as: UTF8.self)) }
    }

    func open(bearerToken: String) async throws -> any WebSocketSession { self }

    func send(_ text: String) async throws {
        recorded.withLock { $0.append(text) }
        let message = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
        guard let type = message["type"] as? String, let requestID = message["request_id"] as? String else { return }
        var reply: [String: Any]
        switch type {
        case "hello":
            reply = [
                "type": "welcome", "protocol_version": HostServiceProtocol.version, "host_service_version": "0.19.0",
                "herdr": ["version": "0.9.5", "protocol": 22, "capabilities": [String]()] as [String: Any], "read_only": readOnly,
            ]
            if let features { reply["features"] = features }
        case "agent_requests.subscribe":
            let stream = message["stream_id"] as? String ?? ""
            streamID.withLock { $0 = stream }
            let list = try JSONSerialization.jsonObject(with: Data("[\(pending)]".utf8))
            reply = ["type": "agent_requests.subscribe.result", "stream_id": stream, "pending": list]
        case "agent_requests.unsubscribe":
            reply = ["type": "agent_requests.unsubscribe.result", "stream_id": message["stream_id"] as? String ?? ""]
        case "permission.answer":
            if let answerError {
                reply = ["type": "error", "code": answerError, "message": "x"]
            } else {
                reply = ["type": "permission.answer.result", "agent_request_id": message["agent_request_id"] as? String ?? ""]
                if let messageDelivered { reply["message_delivered"] = messageDelivered }
            }
        case "question.answer":
            if let answerError {
                reply = ["type": "error", "code": answerError, "message": "x"]
            } else {
                var result = try JSONSerialization.jsonObject(with: Data(questionResult.utf8)) as? [String: Any] ?? [:]
                result["type"] = "question.answer.result"
                result["agent_request_id"] = message["agent_request_id"] as? String ?? ""
                reply = result
            }
        default:
            return
        }
        reply["request_id"] = requestID
        await mailbox.put(String(decoding: try JSONSerialization.data(withJSONObject: reply), as: UTF8.self))
    }

    func receive() async throws -> WebSocketMessage { .text(await mailbox.take()) }
    func sendPing() async throws {}
    func close() async {}
}

private actor RequestMailbox {
    private var queued: [String] = []
    private var waiting: [CheckedContinuation<String, Never>] = []

    func put(_ text: String) {
        if waiting.isEmpty {
            queued.append(text)
        } else {
            waiting.removeFirst().resume(returning: text)
        }
    }

    func take() async -> String {
        if !queued.isEmpty { return queued.removeFirst() }
        return await withCheckedContinuation { waiting.append($0) }
    }
}
