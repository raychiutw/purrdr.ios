import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Synchronization
import PurrdrTestSupport
import Testing

/// 手機核准的畫面 model(#762):唯讀與離線不能答、被 TUI 先答時卡片更新、逾時退回畫面、只看能力不看 Agent 種類。
@MainActor
@Suite("Agent 請求 model")
struct AgentRequestsModelTests {
    /// 腳本化的主機服務:能力、唯讀與推送都由測試控制。
    final class FakeAgentRequestHost: AgentRequestHosting {
        let features: [String]
        /// 連不上、不知道主機宣告了什麼(`hostAdvertises` 回 `nil`)。
        let capabilitiesUnknown: Mutex<Bool>
        let readOnly: Bool
        let subscribeError: (any Error)?
        let answerError: Mutex<(any Error)?>
        let answers = Mutex<[(id: String, choice: PermissionChoice)]>([])
        let subscriptions = Mutex<Int>(0)
        let questionAnswers = Mutex<[SentQuestionAnswer]>([])
        let questionOutcome: HostServiceProtocol.QuestionOutcome
        let actualAnswers: [HostServiceProtocol.QuestionActualAnswer]?
        let leftoverInput: Bool?
        let questionError: (any Error)?
        let beforeAnswer = Mutex<(@Sendable () async throws -> Void)?>(nil)
        /// 結果不明後重讀清單的回覆;`nil` 是讀不到。
        let reread = Mutex<[HostServiceProtocol.AgentRequest]?>(nil)
        let rereads = Mutex<Int>(0)
        func pendingAgentRequests() async throws -> [HostServiceProtocol.AgentRequest] {
            rereads.withLock { $0 += 1 }
            guard let pending = reread.withLock({ $0 }) else { throw HostServiceError.unreachable }
            return pending
        }
        private let continuation = Mutex<AsyncThrowingStream<AgentRequestUpdate, any Error>.Continuation?>(nil)

        struct SentQuestionAnswer: Equatable {
            let id: String
            let action: HostServiceProtocol.QuestionAction
            let answers: [HostServiceProtocol.QuestionAnswerItem]
            let note: String?
        }

        init(
            features: [String] = ["agent_requests", "agent_questions"], readOnly: Bool = false, subscribeError: (any Error)? = nil, answerError: (any Error)? = nil,
            questionOutcome: HostServiceProtocol.QuestionOutcome = .adopted, actualAnswers: [HostServiceProtocol.QuestionActualAnswer]? = nil,
            leftoverInput: Bool? = nil, questionError: (any Error)? = nil,
            capabilitiesUnknown: Bool = false
        ) {
            self.capabilitiesUnknown = Mutex(capabilitiesUnknown)
            self.questionOutcome = questionOutcome
            self.actualAnswers = actualAnswers
            self.leftoverInput = leftoverInput
            self.questionError = questionError
            self.features = features
            self.readOnly = readOnly
            self.subscribeError = subscribeError
            self.answerError = Mutex(answerError)
        }

        func isReadOnlyDevice() async throws -> Bool { readOnly }
        func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? { capabilitiesUnknown.withLock { $0 } ? nil : feature.isAdvertised(in: features) }

        func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
            if let subscribeError {
                subscriptions.withLock { $0 += 1 }
                throw subscribeError
            }
            let (stream, continuation) = AsyncThrowingStream<AgentRequestUpdate, any Error>.makeStream()
            self.continuation.withLock { $0 = continuation }
            subscriptions.withLock { $0 += 1 }
            return stream
        }

        let reasonDelivered = Mutex<Bool?>(nil)
        /// 其他來源的回答結果(`permission.answer.result` 的 `outcome`);設了就回它。
        let receipt = Mutex<PermissionAnswerReceipt?>(nil)
        /// 畫面來源的請求:主機的期限到了(`permission.answer.result` 的 `timed_out`)。
        let timedOut = Mutex<Bool>(false)

        func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt {
            answers.withLock { $0.append((agentRequestID, choice)) }
            if let hook = beforeAnswer.withLock({ $0 }) { try await hook() }
            if let error = answerError.withLock({ $0 }) { throw error }
            if let receipt = receipt.withLock({ $0 }) { return receipt }
            return PermissionAnswerReceipt(reasonDelivered: reasonDelivered.withLock { $0 }, outcome: timedOut.withLock { $0 } ? .timedOut : nil)
        }

        func answerQuestion(
            agentRequestID: String, action: HostServiceProtocol.QuestionAction,
            answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
        ) async throws -> HostServiceProtocol.QuestionAnswerResult {
            questionAnswers.withLock { $0.append(.init(id: agentRequestID, action: action, answers: answers, note: note)) }
            if let questionError { throw questionError }
            return .init(requestId: "r", agentRequestId: agentRequestID, outcome: questionOutcome, actualAnswers: actualAnswers, leftoverInput: leftoverInput)
        }

        func push(_ update: AgentRequestUpdate) { continuation.withLock { $0 }?.yield(update) }
        func end(throwing error: (any Error)? = nil) { continuation.withLock { $0 }?.finish(throwing: error) }
    }


    private static func permission(_ id: String, pane: String = "w1:p6") -> HostServiceProtocol.AgentRequest {
        AgentRequestBoardTests.permission(id, pane: pane)
    }

    /// 開始觀察並等到訂閱的第一份清單套用完。
    private static func startObserving(_ model: AgentRequestsModel, host: FakeAgentRequestHost, pending: [HostServiceProtocol.AgentRequest] = []) async throws -> Task<Void, Never> {
        let observing = Task { await model.observe() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == 0 }
        host.push(.snapshot(pending))
        try await pollWhile { !model.isLive }
        return observing
    }

    @Test("推來權限請求:那個 Pane 有等待中的卡")
    func openedShowsCard() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host)

        host.push(.opened(Self.permission("a")))
        try await pollWhile { model.card(forPane: "w1:p6") == nil }

        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        observing.cancel()
    }

    @Test("答:送出選擇、卡片立刻收掉")
    func answerSendsAndMarksAnswered() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(outcome == .sent)
        #expect(host.answers.withLock { $0.map(\.id) } == ["a"])
        #expect(host.answers.withLock { $0.first?.choice } == .allowOnce)
        #expect(model.card(forPane: "w1:p6") == nil)
        #expect(model.board.cards.first { $0.id == "a" }?.resolution == .answered)
        observing.cancel()
    }

    @Test("唯讀裝置不能答:不送出,卡片仍在等")
    func readOnlyCannotAnswer() async throws {
        let host = FakeAgentRequestHost(readOnly: true)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(model.availability == .readOnly)
        #expect(outcome == .blocked(.readOnly))
        #expect(host.answers.withLock { $0.isEmpty })
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        observing.cancel()
    }

    @Test("離線不能答:串流中斷後不送出也不排隊")
    func offlineCannotAnswer() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        host.end(throwing: HostServiceError.connectionLost)
        await observing.value
        let outcome = await model.answer(.deny, forPane: "w1:p6")

        #expect(!model.isOnline)
        #expect(model.availability == .offline)
        #expect(outcome == .blocked(.offline))
        #expect(host.answers.withLock { $0.isEmpty })
    }

    @Test("連不上就訂閱失敗:標成離線")
    func subscribeFailureMarksOffline() async {
        let host = FakeAgentRequestHost(subscribeError: HostServiceError.unreachable)
        let model = AgentRequestsModel(host: host)

        await model.observe()

        #expect(!model.isOnline)
        #expect(model.availability == .offline)
    }

    @Test("主機服務沒宣告 agent_requests:不訂閱、沒有卡、畫面讀出的提示照舊")
    func unsupportedHostHasNoCards() async {
        let host = FakeAgentRequestHost(features: ["herdr_theme"])
        let model = AgentRequestsModel(host: host)

        await model.observe()

        #expect(model.availability == .unsupported)
        #expect(host.subscriptions.withLock { $0 } == 0)
        #expect(model.card(forPane: "w1:p6") == nil)
    }

    @Test("被 TUI 先答:同一張卡更新、不再能答、也不隱藏畫面提示")
    func answeredOnTerminalUpdatesCard() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        host.push(.closed(id: "a", outcome: .answeredOnTerminal))
        // 卡片收掉後 `card(forPane:)` 是 nil,要看看板裡記住的結果(等 `isAwaiting` 會空等到期限,#1625)。
        try await pollWhile { model.board.cards.first?.resolution == nil }
        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(model.card(forPane: "w1:p6") == nil)
        #expect(model.board.cards.first?.resolution == .answeredOnTerminal)
        #expect(outcome == .ended)
        #expect(host.answers.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("逾時:卡片結束並留下說明(請使用者到終端機)")
    func timeoutKeepsAnExplanation() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        host.push(.closed(id: "a", outcome: .timedOut))
        try await pollWhile { model.card(forPane: "w1:p6")?.isAwaiting != false }

        #expect(model.card(forPane: "w1:p6")?.resolution?.showsResult == true)
        observing.cancel()
    }

    @Test("回答時請求已結束(被別處答掉):不當成成功;之後的結束通知以主機為準")
    func answerRacingTerminalIsEnded() async throws {
        let host = FakeAgentRequestHost(answerError: AgentRequestError.gone)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")
        #expect(outcome == .ended)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == false)

        host.push(.closed(id: "a", outcome: .answeredOnTerminal))
        try await pollWhile { model.board.cards.first?.resolution != .answeredOnTerminal }
        observing.cancel()
    }

    @Test("權限回答被主機回只能在終端機回答:terminalOnly,卡片仍在等、不當成已結束")
    func answerTerminalOnlyKeepsCardAwaiting() async throws {
        let host = FakeAgentRequestHost(answerError: AgentRequestError.terminalOnly)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(outcome == .terminalOnly)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        observing.cancel()
    }

    @Test("提問回答被主機回只能在終端機回答:terminalOnly,卡片仍在等")
    func questionTerminalOnlyFromHostKeepsCardAwaiting() async throws {
        let host = FakeAgentRequestHost(questionError: AgentRequestError.terminalOnly)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1")])

        let outcome = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")

        #expect(outcome == .terminalOnly)
        #expect(model.board.cards.first { $0.id == "q1" }?.isAwaiting == true)
        observing.cancel()
    }

    @Test("回答被主機拒絕唯讀:之後都是唯讀")
    func answerRejectedAsReadOnlyLatches() async throws {
        let host = FakeAgentRequestHost(answerError: HostServiceError.readOnlyDevice)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.deny, forPane: "w1:p6")

        #expect(outcome == .failed)
        #expect(model.isReadOnly)
        #expect(model.availability == .readOnly)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        observing.cancel()
    }

    @Test("回答時連線斷了:標成離線、卡片仍在等,不自動重送")
    func answerConnectionLostGoesOffline() async throws {
        let host = FakeAgentRequestHost(answerError: HostServiceError.connectionLost)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(outcome == .failed)
        #expect(!model.isOnline)
        #expect(host.answers.withLock { $0.count } == 1)
        observing.cancel()
    }

    private static let unknownOutcome = HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost)

    /// 斷線後重新訂閱,套用主機最新的清單。
    private static func reconnect(
        _ model: AgentRequestsModel, host: FakeAgentRequestHost, after observing: Task<Void, Never>,
        pending: [HostServiceProtocol.AgentRequest]
    ) async throws -> Task<Void, Never> {
        host.end(throwing: HostServiceError.connectionLost)
        await observing.value
        let subscriptions = host.subscriptions.withLock { $0 }
        let again = Task { await model.observe() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == subscriptions }
        host.push(.snapshot(pending))
        try await pollWhile { !model.isLive }
        return again
    }

    @Test(
        "核准送出後結果不明:卡片顯示無法確認、不自動重送",
        arguments: [PermissionChoice.allowOnce, .deny, .denyWithReason("改用 rg"), .option(1), .optionWithText(1, "改用 rg")])
    func permissionOutcomeUnknown(choice: PermissionChoice) async throws {
        let host = FakeAgentRequestHost(features: ["agent_requests", "deny_reason"], answerError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let outcome = await model.answer(choice, forPane: "w1:p6")

        #expect(outcome == .unconfirmed)
        #expect(model.card(forPane: "w1:p6")?.resolution == .unconfirmed)
        #expect(!model.isOnline)
        #expect(host.answers.withLock { $0.count } == 1)
        observing.cancel()
    }

    @Test("核准結果不明,重連後主機仍在等:可以再答")
    func unknownPermissionStillPendingCanBeAnsweredAgain() async throws {
        let host = FakeAgentRequestHost(answerError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host)
        var observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        _ = await model.answer(.allowOnce, forPane: "w1:p6")

        observing = try await Self.reconnect(model, host: host, after: observing, pending: [Self.permission("a")])
        host.answerError.withLock { $0 = nil }

        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        #expect(await model.answer(.allowOnce, forPane: "w1:p6") == .sent)
        observing.cancel()
    }

    @Test("核准結果不明,重連後主機已不在等:說明來不及")
    func unknownPermissionHandledIsCleared() async throws {
        let host = FakeAgentRequestHost(answerError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host)
        var observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        _ = await model.answer(.allowOnce, forPane: "w1:p6")

        observing = try await Self.reconnect(model, host: host, after: observing, pending: [])

        #expect(model.card(forPane: "w1:p6")?.resolution == .answerMissed)
        observing.cancel()
    }

    @Test("主機自己回報無法確認:之後的清單不把卡片重新打開")
    func hostDeclaredUnconfirmedStaysResolved() async throws {
        let host = FakeAgentRequestHost()
        host.timedOut.withLock { $0 = true }
        let model = AgentRequestsModel(host: host)
        var observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        _ = await model.answer(.allowOnce, forPane: "w1:p6")

        observing = try await Self.reconnect(model, host: host, after: observing, pending: [Self.permission("a")])

        #expect(model.card(forPane: "w1:p6")?.resolution == .unconfirmed)
        observing.cancel()
    }

    @Test("主機的結束通知比斷線早到:不改回無法確認")
    func closedBeforeFailureWins() async throws {
        let host = FakeAgentRequestHost(answerError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        host.beforeAnswer.withLock {
            $0 = { @Sendable in
                host.push(.closed(id: "a", outcome: .answered))
                try await waitUntil { await model.board.cards.first?.resolution != nil }
            }
        }

        _ = await model.answer(.allowOnce, forPane: "w1:p6")

        #expect(model.card(forPane: "w1:p6") == nil)
        observing.cancel()
    }

    @Test("提問送出後結果不明:卡片顯示無法確認、草稿留著;重連後仍在等可以再答")
    func questionOutcomeUnknownKeepsDraft() async throws {
        let store = MemoryDraftStore()
        let draft = QuestionAnswerSession(content: Self.question("q1").question!)
        store.save(draft, requestID: "q1")
        let host = FakeAgentRequestHost(questionError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host, draftStore: store)
        var observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1")])

        let outcome = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")

        #expect(outcome == .unconfirmed(leftoverInput: false))
        #expect(model.card(forPane: "w1:p6")?.resolution == .unconfirmed)
        #expect(!model.isOnline)
        #expect(host.questionAnswers.withLock { $0.count } == 1)

        // 斷線期間別的更新(清理草稿)不能把它刪掉。
        observing = try await Self.reconnect(model, host: host, after: observing, pending: [Self.question("q1")])

        #expect(store.load(requestID: "q1") == draft)
        #expect(model.awaitingQuestionCard(forPane: "w1:p6")?.id == "q1")
        observing.cancel()
    }

    @Test("提問結果不明後收到其他更新:草稿仍在;重連後主機已不在等才收掉並刪草稿")
    func unknownQuestionHandledIsCleared() async throws {
        let store = MemoryDraftStore()
        store.save(QuestionAnswerSession(content: Self.question("q1").question!), requestID: "q1")
        let host = FakeAgentRequestHost(questionError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host, draftStore: store)
        var observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1")])
        _ = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        host.push(.opened(Self.permission("p", pane: "w1:p7")))
        try await pollWhile { model.card(forPane: "w1:p7") == nil }
        #expect(store.load(requestID: "q1") != nil)

        observing = try await Self.reconnect(model, host: host, after: observing, pending: [])

        #expect(model.card(forPane: "w1:p6")?.resolution == .answerMissed)
        #expect(store.load(requestID: "q1") == nil)
        observing.cancel()
    }

    @Test("結果不明後同一個 Pane 來了新提問:舊卡與草稿留到主機清單回來")
    func newRequestOnSamePaneKeepsUnknownDraft() async throws {
        let store = MemoryDraftStore()
        store.save(QuestionAnswerSession(content: Self.question("q1").question!), requestID: "q1")
        let host = FakeAgentRequestHost(questionError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host, draftStore: store)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1")])
        _ = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")

        host.push(.opened(Self.question("q2")))
        try await pollWhile { model.awaitingQuestionCard(forPane: "w1:p6") == nil }

        #expect(store.load(requestID: "q1") != nil)
        #expect(model.board.cards.map(\.id) == ["q1", "q2"])
        observing.cancel()
    }

    @Test("結果不明後主機推來定論:以主機為準,之後的清單不再改它")
    func hostClosureSettlesUnknownOutcome() async throws {
        let host = FakeAgentRequestHost(answerError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host)
        var observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        _ = await model.answer(.allowOnce, forPane: "w1:p6")
        host.push(.closed(id: "a", outcome: .timedOut))
        try await pollWhile { model.board.cards.first?.resolution != .timedOut }

        observing = try await Self.reconnect(model, host: host, after: observing, pending: [])

        #expect(model.card(forPane: "w1:p6")?.resolution == .timedOut)
        observing.cancel()
    }

    @Test("沒有那個 Pane 的卡:不送出")
    func noCardNothingSent() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host)

        let outcome = await model.answer(.allowOnce, forPane: "w9:p9")

        #expect(outcome == .ended)
        #expect(host.answers.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("run:串流中斷後等一下重新訂閱,新的清單取代舊的")
    func runResubscribesAfterDrop() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let slept = Mutex(0)
        let running = Task { await model.run(sleep: { _ in slept.withLock { $0 += 1 } }) }
        try await pollWhile { host.subscriptions.withLock({ $0 }) < 1 }
        host.push(.snapshot([Self.permission("a")]))
        try await pollWhile { model.card(forPane: "w1:p6") == nil }

        host.end(throwing: HostServiceError.connectionLost)
        try await pollWhile { host.subscriptions.withLock({ $0 }) < 2 }
        host.push(.snapshot([]))
        try await pollWhile { model.card(forPane: "w1:p6") != nil }

        #expect(slept.withLock { $0 } >= 1)
        #expect(model.board.cards.first?.resolution == .gone)
        running.cancel()
    }

    // MARK: 提問卡(#807)

    private static func question(_ id: String, pane: String = "w1:p6", terminalOnly: Bool? = nil) -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: id, kind: .question, paneId: pane, sessionId: "s", openedAt: 1,
            question: .init(
                questions: [.init(question: "Q", options: [.init(label: "甲"), .init(label: "乙")], multiSelect: false)],
                terminalOnly: terminalOnly))
    }

    private final class MemoryDraftStore: QuestionDraftStoring {
        let drafts = Mutex<[String: QuestionAnswerSession]>([:])
        func load(requestID: String) -> QuestionAnswerSession? { drafts.withLock { $0[requestID] } }
        func save(_ session: QuestionAnswerSession, requestID: String) { drafts.withLock { $0[requestID] = session } }
        func delete(requestID: String) { drafts.withLock { $0[requestID] = nil } }
        func storedRequestIDs() -> [String] { drafts.withLock { Array($0.keys) } }
    }

    private static let chosenA = [HostServiceProtocol.QuestionAnswerItem(selected: ["甲"])]

    @Test("提問:送出整組答案,採用後卡片收掉、所選選項留在對話裡")
    func questionAdoptedMarksAnswered() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1")])

        let outcome = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")

        #expect(outcome == .adopted)
        #expect(host.questionAnswers.withLock { $0 } == [.init(id: "q1", action: .answer, answers: Self.chosenA, note: nil)])
        #expect(model.card(forPane: "w1:p6") == nil)
        #expect(model.board.cards.first { $0.id == "q1" }?.resolution == .answered)
        observing.cancel()
    }

    @Test("提問:先討論帶說明、取消提問不帶答案")
    func questionDiscussAndCancelAreForwarded() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1"), Self.question("q2", pane: "w1:p7")])

        _ = await model.answerQuestion(.discuss, answers: Self.chosenA, note: "先聊聊", forRequest: "q1")
        _ = await model.answerQuestion(.cancel, forRequest: "q2")

        #expect(host.questionAnswers.withLock { $0 } == [
            .init(id: "q1", action: .discuss, answers: Self.chosenA, note: "先聊聊"),
            .init(id: "q2", action: .cancel, answers: [], note: nil),
        ])
        observing.cancel()
    }

    @Test("提問:已在電腦上被別處答掉,卡片顯示實際答案,之後的結束通知不蓋掉它")
    func questionAnsweredElsewhereKeepsActualAnswers() async throws {
        let actual = [HostServiceProtocol.QuestionActualAnswer(question: "Q", answer: "乙")]
        let host = FakeAgentRequestHost(questionOutcome: .answeredElsewhere, actualAnswers: actual)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1")])

        let outcome = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        host.push(.closed(id: "q1", outcome: .answered))
        // 哨兵:事件依序處理,排在後面的新提問出現代表結束通知已處理過。
        host.push(.opened(Self.question("q2", pane: "w1:p7")))
        try await waitUntil { model.card(forPane: "w1:p7") != nil }

        #expect(outcome == .answeredElsewhere(actual))
        #expect(model.card(forPane: "w1:p6")?.resolution == .answeredElsewhere(actual: actual))
        observing.cancel()
    }

    @Test("提問:題目已不在(gone)或還沒確認(unconfirmed):卡片退回看畫面,不自動重送")
    func questionGoneAndUnconfirmedFallBackWithoutResend() async throws {
        let goneHost = FakeAgentRequestHost(questionOutcome: .gone)
        let goneModel = AgentRequestsModel(host: goneHost)
        let goneObserving = try await Self.startObserving(goneModel, host: goneHost, pending: [Self.question("q1")])
        let unconfirmedHost = FakeAgentRequestHost(questionOutcome: .unconfirmed, leftoverInput: true)
        let unconfirmedModel = AgentRequestsModel(host: unconfirmedHost)
        let unconfirmedObserving = try await Self.startObserving(unconfirmedModel, host: unconfirmedHost, pending: [Self.question("q1")])

        let goneOutcome = await goneModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        let unconfirmedOutcome = await unconfirmedModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        _ = await unconfirmedModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")

        #expect(goneOutcome == .gone)
        #expect(goneModel.card(forPane: "w1:p6")?.resolution == .answerMissed)
        #expect(unconfirmedOutcome == .unconfirmed(leftoverInput: true))
        #expect(unconfirmedModel.card(forPane: "w1:p6")?.resolution == .unconfirmed)
        #expect(unconfirmedHost.questionAnswers.withLock { $0.count } == 1)
        goneObserving.cancel()
        unconfirmedObserving.cancel()
    }

    @Test("提問:唯讀與離線不能送、也不排隊;只能到終端機回答的題目不送")
    func questionBlockedWhenReadOnlyOfflineOrTerminalOnly() async throws {
        let readOnlyHost = FakeAgentRequestHost(readOnly: true)
        let readOnlyModel = AgentRequestsModel(host: readOnlyHost)
        let readOnlyObserving = try await Self.startObserving(readOnlyModel, host: readOnlyHost, pending: [Self.question("q1")])
        let terminalHost = FakeAgentRequestHost()
        let terminalModel = AgentRequestsModel(host: terminalHost)
        let terminalObserving = try await Self.startObserving(terminalModel, host: terminalHost, pending: [Self.question("q1", terminalOnly: true)])

        let readOnlyOutcome = await readOnlyModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        let terminalOutcome = await terminalModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        terminalHost.end(throwing: HostServiceError.connectionLost)
        await terminalObserving.value
        let offlineOutcome = await terminalModel.answerQuestion(.cancel, forRequest: "q1")

        #expect(readOnlyOutcome == .blocked(.readOnly))
        #expect(terminalOutcome == .terminalOnly)
        #expect(offlineOutcome == .blocked(.offline))
        #expect(readOnlyHost.questionAnswers.withLock { $0.isEmpty })
        #expect(terminalHost.questionAnswers.withLock { $0.isEmpty })
        readOnlyObserving.cancel()
    }

    @Test("提問:送出時請求已結束 → ended;被拒唯讀 → 之後都是唯讀;斷線 → 離線且卡片仍在等")
    func questionSendErrorsMapToOutcomes() async throws {
        let goneHost = FakeAgentRequestHost(questionError: AgentRequestError.gone)
        let goneModel = AgentRequestsModel(host: goneHost)
        let goneObserving = try await Self.startObserving(goneModel, host: goneHost, pending: [Self.question("q1")])
        let readOnlyHost = FakeAgentRequestHost(questionError: HostServiceError.readOnlyDevice)
        let readOnlyModel = AgentRequestsModel(host: readOnlyHost)
        let readOnlyObserving = try await Self.startObserving(readOnlyModel, host: readOnlyHost, pending: [Self.question("q1")])
        let lostHost = FakeAgentRequestHost(questionError: HostServiceError.connectionLost)
        let lostModel = AgentRequestsModel(host: lostHost)
        let lostObserving = try await Self.startObserving(lostModel, host: lostHost, pending: [Self.question("q1")])

        let goneOutcome = await goneModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        let readOnlyOutcome = await readOnlyModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        let lostOutcome = await lostModel.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")

        #expect(goneOutcome == .ended)
        #expect(readOnlyOutcome == .failed)
        #expect(lostOutcome == .failed)
        #expect(goneModel.card(forPane: "w1:p6")?.isAwaiting == false)
        #expect(readOnlyModel.isReadOnly)
        #expect(!lostModel.isOnline)
        #expect(lostModel.card(forPane: "w1:p6")?.isAwaiting == true)
        goneObserving.cancel()
        readOnlyObserving.cancel()
        lostObserving.cancel()
    }

    @Test("沒有這張卡或不是提問:不送出")
    func answerQuestionWithoutQuestionCardSendsNothing() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("p1")])

        let missing = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "nope")
        let notAQuestion = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "p1")

        #expect(missing == .ended)
        #expect(notAQuestion == .ended)
        #expect(host.questionAnswers.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("提問期間不能送一般訊息;結束後可以;權限卡不影響")
    func pendingQuestionBlocksMessageSending() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1"), Self.permission("p1", pane: "w1:p7")])

        #expect(model.blocksMessageSending(paneID: "w1:p6"))
        #expect(!model.blocksMessageSending(paneID: "w1:p7"))
        #expect(!model.blocksMessageSending(paneID: "w9:p9"))

        host.push(.closed(id: "q1", outcome: .answeredOnTerminal))
        try await pollWhile { model.blocksMessageSending(paneID: "w1:p6") }

        #expect(!model.blocksMessageSending(paneID: "w1:p6"))
        observing.cancel()
    }

    @Test("草稿:提問還在等就留著;被 TUI 先答、自己送出、逾時就刪")
    func draftsAreDeletedWhenQuestionEnds() async throws {
        let store = MemoryDraftStore()
        let draft = QuestionAnswerSession(content: Self.question("a").question!)
        for id in ["a", "b", "c", "d"] { store.save(draft, requestID: id) }
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host, draftStore: store)
        let pending = [
            Self.question("a", pane: "w1:p1"), Self.question("b", pane: "w1:p2"),
            Self.question("c", pane: "w1:p3"), Self.question("d", pane: "w1:p4"),
        ]
        let observing = try await Self.startObserving(model, host: host, pending: pending)
        #expect(Set(store.drafts.withLock { $0.keys }) == ["a", "b", "c", "d"])

        host.push(.closed(id: "b", outcome: .answeredOnTerminal))
        host.push(.closed(id: "c", outcome: .timedOut))
        _ = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "d")
        try await pollWhile { store.drafts.withLock { $0.count } > 1 }

        #expect(Set(store.drafts.withLock { $0.keys }) == ["a"])
        observing.cancel()
    }

    @Test("snapshot 裡沒有的提問,草稿也刪(重連後對帳)")
    func staleSnapshotDeletesDraft() async throws {
        let store = MemoryDraftStore()
        store.save(QuestionAnswerSession(content: Self.question("a").question!), requestID: "a")
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host, draftStore: store)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("a")])

        host.push(.snapshot([]))
        try await pollWhile { store.drafts.withLock { !$0.isEmpty } }

        #expect(store.drafts.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("上次留下、請求已不存在的草稿:第一份清單套用後就清掉")
    func orphanDraftsAreRemovedOnFirstSnapshot() async throws {
        let store = MemoryDraftStore()
        let content = Self.question("x").question!
        store.save(QuestionAnswerSession(content: content), requestID: "old")
        store.save(QuestionAnswerSession(content: content), requestID: "a")
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host, draftStore: store)

        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("a")])

        #expect(Set(store.drafts.withLock { $0.keys }) == ["a"])
        observing.cancel()
    }

    @Test("草稿:存了再還原(重開還在);題目形狀變了就從頭來;已結束的提問不再存")
    func draftRestoresOnlyWhenShapeMatches() async throws {
        let store = MemoryDraftStore()
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host, draftStore: store)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.question("a")])
        let card = try model.board.cards.element(at: 0)
        var session = model.draft(for: card)!
        session.tapOption(1)
        model.saveDraft(session, forRequest: "a")

        #expect(model.draft(for: card) == session)
        let changed = HostServiceProtocol.AgentRequest(
            agentRequestId: "a", kind: .question, paneId: "w1:p6", sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Q", options: [.init(label: "只有一個")], multiSelect: false)]))
        #expect(model.draft(for: AgentRequestCard(request: changed, resolution: nil))?.answerItems() == [.init()])

        host.push(.closed(id: "a", outcome: .answeredOnTerminal))
        try await pollWhile { try model.board.cards.element(at: 0).isAwaiting }
        model.saveDraft(session, forRequest: "a")
        #expect(store.drafts.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("同一個 Pane 有多個提問:一次一張、先到先答,標示第幾個與來源")
    func queuedQuestionsAreAnsweredOneAtATime() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let first = Self.question("q1")
        var second = Self.question("q2")
        second.sessionId = "abcdef0123456789"
        let otherPane = Self.question("q3", pane: "w1:p7")
        let observing = try await Self.startObserving(model, host: host, pending: [first, second, otherPane, Self.permission("p1", pane: "w1:p6")])

        #expect(model.awaitingQuestionCard(forPane: "w1:p6")?.id == "q1")
        #expect(model.questionQueuePosition(ofRequest: "q1") == .init(index: 1, total: 2, source: "s"))
        #expect(model.questionQueuePosition(ofRequest: "q2") == .init(index: 2, total: 2, source: "abcdef01"))
        #expect(model.questionQueuePosition(ofRequest: "q3") == .init(index: 1, total: 1, source: "s"))
        #expect(model.questionQueuePosition(ofRequest: "p1") == nil)
        #expect(model.questionQueuePosition(ofRequest: "nope") == nil)

        host.push(.closed(id: "q1", outcome: .answeredOnTerminal))
        try await pollWhile { model.awaitingQuestionCard(forPane: "w1:p6")?.id == "q1" }

        #expect(model.awaitingQuestionCard(forPane: "w1:p6")?.id == "q2")
        #expect(model.questionQueuePosition(ofRequest: "q2") == .init(index: 1, total: 1, source: "abcdef01"))
        observing.cancel()
    }

    @Test("主機沒宣告 agent_questions:不支援提問(畫面顯示到終端機回答)")
    func questionSupportFollowsCapability() async throws {
        let withHost = FakeAgentRequestHost()
        let withModel = AgentRequestsModel(host: withHost)
        let withObserving = try await Self.startObserving(withModel, host: withHost)
        let withoutHost = FakeAgentRequestHost(features: ["agent_requests"])
        let withoutModel = AgentRequestsModel(host: withoutHost)
        let withoutObserving = try await Self.startObserving(withoutModel, host: withoutHost)

        #expect(withModel.supportsQuestions)
        #expect(!withoutModel.supportsQuestions)
        withObserving.cancel()
        withoutObserving.cancel()
    }

    // MARK: 拒絕並說明(#900)

    private static func answerDeny(_ text: String, features: [String] = ["agent_requests", "deny_reason"], readOnly: Bool = false, delivered: Bool? = nil)
        async throws -> (outcome: AgentRequestsModel.AnswerOutcome, sent: [PermissionChoice], supports: Bool, resolution: AgentRequestResolution?)
    {
        let host = FakeAgentRequestHost(features: features, readOnly: readOnly)
        host.reasonDelivered.withLock { $0 = delivered }
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        let outcome = await model.answer(.denyWithReason(text), forPane: "w1:p6")
        observing.cancel()
        return (outcome, host.answers.withLock { $0.map(\.choice) }, model.supportsDenyReason, model.board.cards.first?.resolution)
    }

    @Test("拒絕並說明:主機宣告 deny_reason,理由(去頭尾空白)原樣送出")
    func denyWithReasonSendsTrimmedReason() async throws {
        let result = try await Self.answerDeny("  改用 rg  ")
        #expect(result.supports)
        #expect(result.outcome == .sent)
        #expect(result.sent == [.denyWithReason("改用 rg")])
    }

    @Test("拒絕並說明:舊主機沒宣告 deny_reason,照舊拒絕、不帶理由")
    func oldHostFallsBackToPlainDeny() async throws {
        let result = try await Self.answerDeny("改用 rg", features: ["agent_requests"])
        #expect(!result.supports)
        #expect(result.outcome == .sent)
        #expect(result.sent == [.deny])
    }

    @Test("拒絕並說明:舊主機只在能答時提示更新主機服務;新主機、唯讀、離線都不提示")
    func updateHintOnlyForOldHostThatCanAnswer() async throws {
        func hint(features: [String], readOnly: Bool = false) async throws -> Bool {
            let host = FakeAgentRequestHost(features: features, readOnly: readOnly)
            let model = AgentRequestsModel(host: host)
            let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
            defer { observing.cancel() }
            return model.showsDenyReasonUpdateHint
        }
        #expect(try await hint(features: ["agent_requests"]))
        #expect(try await !hint(features: ["agent_requests", "deny_reason"]))
        #expect(try await !hint(features: ["agent_requests"], readOnly: true))
        // 離線(訂閱中斷):舊主機也不提示。
        let host = FakeAgentRequestHost(features: ["agent_requests"])
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        host.end(throwing: HostServiceError.connectionLost)
        await observing.value
        #expect(!model.isOnline)
        #expect(!model.showsDenyReasonUpdateHint)
    }

    @Test("拒絕並說明:更新提示的連結只在提示出現時才有,沒有主機頁就沒有")
    func updateLinkFollowsHint() async throws {
        let url = try #require(URL(string: "purrdr://settings/host/00000000-0000-4000-8000-000000000001"))
        func link(features: [String], readOnly: Bool = false, url: URL? = url) async throws -> URL? {
            let host = FakeAgentRequestHost(features: features, readOnly: readOnly)
            let model = AgentRequestsModel(host: host, hostSettingsURL: url)
            let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
            defer { observing.cancel() }
            return model.denyReasonUpdateLink
        }
        #expect(try await link(features: ["agent_requests"]) == url)
        #expect(try await link(features: ["agent_requests", "deny_reason"]) == nil)
        #expect(try await link(features: ["agent_requests"], readOnly: true) == nil)
        #expect(try await link(features: ["agent_requests"], url: nil) == nil)
    }

    @Test("拒絕並說明:理由只有空白就是一般拒絕")
    func blankReasonIsPlainDeny() async throws {
        let result = try await Self.answerDeny("  \n ")
        #expect(result.sent == [.deny])
    }

    @Test("拒絕並說明:理由含機密就擋下、什麼都不送")
    func secretInReasonIsBlocked() async throws {
        let result = try await Self.answerDeny("用這組 password=hunter2hunter2 登入")
        guard case .secretDetected(let findings) = result.outcome else {
            Issue.record("預期 secretDetected,實際 \(result.outcome)")
            return
        }
        #expect(!findings.isEmpty)
        #expect(result.sent.isEmpty)
    }

    @Test("拒絕並說明:主機說理由沒送到,結果是已拒絕但理由沒送到")
    func reasonNotDelivered() async throws {
        let result = try await Self.answerDeny("改用 rg", delivered: false)
        #expect(result.outcome == .sentReasonNotDelivered)
        #expect(result.resolution == .deniedReasonNotDelivered)
        #expect(result.sent == [.denyWithReason("改用 rg")])
    }

    @Test("拒絕並說明:唯讀裝置不能答")
    func readOnlyCannotDenyWithReason() async throws {
        let result = try await Self.answerDeny("改用 rg", readOnly: true)
        #expect(result.outcome == .blocked(.readOnly))
        #expect(result.sent.isEmpty)
    }
    // MARK: Codex 核准與提問(#1048)

    @Test("Codex 核准的請求(選項一律空):只有允許一次與拒絕;允許一次送 allow_once,不帶 Claude 選項")
    func codexPermissionHasNoOptions() async throws {
        let host = FakeAgentRequestHost(features: ["agent_requests", "deny_reason", "codex_approval"])
        let model = AgentRequestsModel(host: host)
        let codex = HostServiceProtocol.AgentRequest(
            agentRequestId: "c1", kind: .permission, paneId: "w1:p1", sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: #"{"command":"echo hi","cwd":"/tmp"}"#, options: []))
        let observing = try await Self.startObserving(model, host: host, pending: [codex])

        #expect(model.card(forPane: "w1:p1")?.request.permission?.options.isEmpty == true)
        #expect(await model.answer(.allowOnce, forPane: "w1:p1") == .sent)
        #expect(host.answers.withLock { $0.map(\.choice) } == [.allowOnce])
        observing.cancel()
    }

    @Test("拒絕理由預檢(#1063):超過 2,000 字元不送主機;剛好 2,000 照送;單位是 Unicode 字元、去前後空白後")
    func reasonLengthIsPrecheckedLocally() async throws {
        let host = FakeAgentRequestHost(features: ["agent_requests", "deny_reason"])
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let tooLong = await model.answer(.denyWithReason(String(repeating: "長", count: 2_001)), forPane: "w1:p6")
        #expect(tooLong == .reasonTooLong)
        #expect(host.answers.withLock { $0 }.isEmpty)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)

        let padded = "  " + String(repeating: "a", count: 2_000) + "\n"
        #expect(await model.answer(.denyWithReason(padded), forPane: "w1:p6") == .sent)
        observing.cancel()
    }

    @Test("拒絕理由過長(主機拒收):結果是 reasonTooLong,卡片仍在等、可改短再送")
    func overlongReasonKeepsCardOpen() async throws {
        let host = FakeAgentRequestHost(features: ["agent_requests", "deny_reason", "codex_approval"], answerError: AgentRequestError.reasonRejected)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        let first = await model.answer(.denyWithReason(String(repeating: "長", count: 2_001)), forPane: "w1:p6")

        #expect(first == .reasonTooLong)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        host.answerError.withLock { $0 = nil }
        #expect(await model.answer(.denyWithReason("改短"), forPane: "w1:p6") == .sent)
        #expect(AgentRequestsModel.denyReasonCharacterLimit == 2_000)
        observing.cancel()
    }

    @Test("沒人回答、Agent 就不再等了(gone):卡片從對話收掉")
    func requestGoneWithoutAnswerDisappears() async throws {
        let host = FakeAgentRequestHost(features: ["agent_requests", "codex_approval"])
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        host.push(.closed(id: "a", outcome: .gone))
        try await pollWhile { model.board.cards.first?.isAwaiting != false }

        #expect(model.card(forPane: "w1:p6") == nil)
        observing.cancel()
    }

    @Test("留著說明的卡可以關掉")
    func endedCardCanBeDismissed() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        host.push(.closed(id: "a", outcome: .timedOut))
        try await pollWhile { model.card(forPane: "w1:p6")?.isAwaiting != false }

        model.dismiss("a")

        #expect(model.card(forPane: "w1:p6") == nil)
        observing.cancel()
    }

    @Test("來不及與逾時的說明:顯示一段時間後自動消失")
    func shownResultDisappears() async throws {
        let host = FakeAgentRequestHost(answerError: AgentRequestError.gone)
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])
        _ = await model.answer(.allowOnce, forPane: "w1:p6")
        #expect(model.card(forPane: "w1:p6")?.resolution == .answerMissed)
        let sleeper = RecordingSleeper(fires: { _ in true })

        await model.dismissAfterShown("a", sleep: sleeper.sleep)

        #expect(model.card(forPane: "w1:p6") == nil)
        #expect(await sleeper.requested == [AgentRequestsModel.resultDuration])
        observing.cancel()
    }

    @Test("說明還沒顯示完就離開畫面:不收掉,下次看到再重新計時;還在等的卡不會自動消失")
    func unseenResultAndAwaitingCardStay() async throws {
        let host = FakeAgentRequestHost()
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a")])

        await model.dismissAfterShown("a", sleep: RecordingSleeper(fires: { _ in true }).sleep)
        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)

        host.push(.closed(id: "a", outcome: .timedOut))
        try await pollWhile { model.card(forPane: "w1:p6")?.isAwaiting != false }
        await model.dismissAfterShown("a", sleep: { _ in throw CancellationError() })
        #expect(model.card(forPane: "w1:p6")?.resolution == .timedOut)
        observing.cancel()
    }

    // MARK: 連線沒斷的逾時:重讀一次主機清單

    private static let timeout = HostRequestOutcomeUnknown(cause: HerdrError.deadlineExceeded)

    /// 答 `a` 逾時(連線沒斷),重讀清單回 `reread`。
    private static func timedOutAnswer(
        reread: [HostServiceProtocol.AgentRequest]?, cause: HostRequestOutcomeUnknown = timeout
    ) async throws -> (AgentRequestsModel, FakeAgentRequestHost, Task<Void, Never>) {
        let host = FakeAgentRequestHost(answerError: cause)
        host.reread.withLock { $0 = reread }
        let model = AgentRequestsModel(host: host)
        let observing = try await startObserving(model, host: host, pending: [permission("a")])
        _ = await model.answer(.allowOnce, forPane: "w1:p6")
        await model.refreshing?.value
        return (model, host, observing)
    }

    @Test("逾時但沒斷線,主機仍在等:重讀一次後可再答,不自動重送")
    func timeoutStillPendingCanAnswerAgain() async throws {
        let (model, host, observing) = try await Self.timedOutAnswer(reread: [Self.permission("a")])
        defer { observing.cancel() }

        #expect(model.card(forPane: "w1:p6")?.isAwaiting == true)
        #expect(host.rereads.withLock { $0 } == 1)
        #expect(host.answers.withLock { $0.count } == 1)
        #expect(host.subscriptions.withLock { $0 } == 1)
    }

    @Test("逾時但沒斷線,主機已不在等:說明來不及,不說已回答")
    func timeoutGoneSaysMissed() async throws {
        let (model, _, observing) = try await Self.timedOutAnswer(reread: [])
        defer { observing.cancel() }

        #expect(model.card(forPane: "w1:p6")?.resolution == .answerMissed)
    }

    @Test("重讀不到清單:維持無法確認,不輪詢")
    func failedRereadStaysUnconfirmed() async throws {
        let (model, host, observing) = try await Self.timedOutAnswer(reread: nil)
        defer { observing.cancel() }

        #expect(model.card(forPane: "w1:p6")?.resolution == .unconfirmed)
        #expect(host.rereads.withLock { $0 } == 1)
    }

    @Test("連線類原因但訂閱沒斷:重讀成功後回到可以答")
    func rereadRestoresOnline() async throws {
        let (model, _, observing) = try await Self.timedOutAnswer(reread: [Self.permission("a")], cause: Self.unknownOutcome)
        defer { observing.cancel() }

        #expect(model.availability == .canAnswer)
    }

    @Test("重讀的清單只處理結果不明的卡:比它新的請求不動")
    func rereadLeavesOtherCardsAlone() async throws {
        let host = FakeAgentRequestHost(answerError: Self.timeout)
        host.reread.withLock { $0 = [] }
        let model = AgentRequestsModel(host: host)
        let observing = try await Self.startObserving(model, host: host, pending: [Self.permission("a"), Self.permission("b", pane: "w1:p7")])
        defer { observing.cancel() }
        _ = await model.answer(.allowOnce, forPane: "w1:p6")
        await model.refreshing?.value

        #expect(model.card(forPane: "w1:p7")?.isAwaiting == true)
    }

    @Test("同一個 Pane 的新卡答完,舊的不明說明不再冒出來", arguments: [true, false])
    func supersededUnknownCardStaysHidden(stillListedAsUnknown: Bool) async throws {
        let store = MemoryDraftStore()
        let host = FakeAgentRequestHost(questionError: Self.unknownOutcome)
        let model = AgentRequestsModel(host: host, draftStore: store)
        var observing = try await Self.startObserving(model, host: host, pending: [Self.question("q1")])
        _ = await model.answerQuestion(.answer, answers: Self.chosenA, forRequest: "q1")
        host.push(.opened(Self.question("q2")))
        try await pollWhile { model.awaitingQuestionCard(forPane: "w1:p6") == nil }
        if !stillListedAsUnknown {
            observing = try await Self.reconnect(model, host: host, after: observing, pending: [Self.question("q2")])
        }

        host.push(.closed(id: "q2", outcome: .answered))
        try await pollWhile { model.awaitingQuestionCard(forPane: "w1:p6") != nil }

        #expect(model.card(forPane: "w1:p6") == nil)
        observing.cancel()
    }
}
