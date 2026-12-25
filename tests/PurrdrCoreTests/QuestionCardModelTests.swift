import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Synchronization
import PurrdrTestSupport
import Testing

/// 提問卡的互動 model(#807):點選項、自行輸入、送出鎖、唯讀與離線、草稿隨改隨存。
@MainActor
@Suite("提問卡 model")
struct QuestionCardModelTests {
    private final class MemoryDraftStore: QuestionDraftStoring {
        let drafts = Mutex<[String: QuestionAnswerSession]>([:])
        func load(requestID: String) -> QuestionAnswerSession? { drafts.withLock { $0[requestID] } }
        func save(_ session: QuestionAnswerSession, requestID: String) { drafts.withLock { $0[requestID] = session } }
        func delete(requestID: String) { drafts.withLock { $0[requestID] = nil } }
        func storedRequestIDs() -> [String] { drafts.withLock { Array($0.keys) } }
    }

    private static func question(
        _ id: String, multi: Bool = false, questionCount: Int = 1, discussAvailable: Bool? = nil
    ) -> HostServiceProtocol.AgentRequest {
        let questions = (1...questionCount).map { number in
            HostServiceProtocol.Question(question: "Q\(number)", options: [.init(label: "甲"), .init(label: "乙")], multiSelect: multi)
        }
        return HostServiceProtocol.AgentRequest(
            agentRequestId: id, kind: .question, paneId: "w1:p6", sessionId: "s", openedAt: 1,
            question: .init(questions: questions, discussAvailable: discussAvailable))
    }

    /// 已訂閱、第一份清單已套用的 model。
    private static func makeReady(
        host: AgentRequestsModelTests.FakeAgentRequestHost, pending: [HostServiceProtocol.AgentRequest], store: MemoryDraftStore = MemoryDraftStore()
    ) async throws -> (model: AgentRequestsModel, card: QuestionCardModel, observing: Task<Void, Never>) {
        let model = AgentRequestsModel(host: host, draftStore: store)
        let observing = Task { await model.observe() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == 0 }
        host.push(.snapshot(pending))
        try await pollWhile { !model.isLive }
        let card = try model.questionCardModel(forRequest: pending.element(at: 0).agentRequestId)!
        return (model, card, observing)
    }

    @Test("單題單選:點了就送出整組答案")
    func singleQuestionTapSubmits() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let (model, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1")])

        await card.tapOption(1)

        #expect(host.questionAnswers.withLock { $0.map(\.answers) } == [[.init(selected: ["乙"])]])
        #expect(try model.board.cards.element(at: 0).resolution == .answered)
        observing.cancel()
    }

    @Test("多題:點選項只前進,不送;最後在檢閱頁按送出才送")
    func multiQuestionSendsFromReview() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", questionCount: 2)])

        await card.tapOption(0)
        await card.tapOption(1)
        #expect(host.questionAnswers.withLock { $0.isEmpty })
        #expect(card.session.isReview)

        await card.send()

        #expect(host.questionAnswers.withLock { $0.map(\.answers) } == [[.init(selected: ["甲"]), .init(selected: ["乙"])]])
        observing.cancel()
    }

    @Test("沒答完不送(檢閱頁的送出按了也沒有動作)")
    func sendIgnoredWhenUnanswered() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", multi: true)])

        await card.send()

        #expect(host.questionAnswers.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("每次改動都存草稿;重新建立 model(模擬 app 重開)後還原")
    func editsAreSavedAsDraft() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let store = MemoryDraftStore()
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", multi: true)], store: store)

        await card.tapOption(1)
        card.setCustomText("備註")

        #expect(store.drafts.withLock { $0["q1"] }?.answerItems() == [.init(selected: ["乙"], text: "備註")])
        let (_, reopened, observingAgain) = try await Self.makeReady(host: AgentRequestsModelTests.FakeAgentRequestHost(), pending: [Self.question("q1", multi: true)], store: store)
        #expect(reopened.session.answerItems() == [.init(selected: ["乙"], text: "備註")])
        observing.cancel()
        observingAgain.cancel()
    }

    @Test("送出中鎖住:同時按兩次只送一次")
    func sendingLocksAgainstDoubleSend() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let (model, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", multi: true)])
        await card.tapOption(0)

        // immediate:第一次送出跑到等主機回覆才讓出,第二次一定在它進行中按下。
        let first = Task.immediate { await card.send() }
        let second = Task.immediate { await card.send() }
        await first.value
        await second.value

        #expect(host.questionAnswers.withLock { $0.count } == 1)
        observing.cancel()
        withExtendedLifetime(model) {}
    }

    @Test("唯讀:不能改也不能送")
    func readOnlyCannotEditOrSend() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(readOnly: true)
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", multi: true)])

        await card.tapOption(0)
        card.setCustomText("x")
        await card.send()

        #expect(!card.canEdit)
        #expect(card.session.answerItems() == [.init()])
        #expect(host.questionAnswers.withLock { $0.isEmpty })
        observing.cancel()
    }

    @Test("離線:草稿可以改、不能送、也不排隊")
    func offlineCanEditButNotSend() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let (model, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", multi: true)])
        host.end(throwing: HostServiceError.connectionLost)
        await observing.value
        defer { withExtendedLifetime(model) {} }

        await card.tapOption(0)
        await card.send()

        #expect(card.canEdit)
        #expect(!card.canSend)
        #expect(card.session.isSelected(option: 0, in: 0))
        #expect(host.questionAnswers.withLock { $0.isEmpty })
    }

    @Test("主機回只能在終端機回答:提示請到終端機,不是送出失敗,草稿保留")
    func terminalOnlyFromHostShowsTerminalNotice() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(questionError: AgentRequestError.terminalOnly)
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1")])

        await card.tapOption(0)

        #expect(card.failure == .terminalOnly)
        #expect(card.session.isSelected(option: 0, in: 0))
        observing.cancel()
    }

    @Test("畫面已變(pane_changed):提示看最新的選項,不是送出失敗,草稿保留")
    func screenChangedShowsItsOwnNotice() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(questionError: HostServiceError.paneChanged)
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1")])

        await card.tapOption(0)

        #expect(card.failure == .screenChanged)
        #expect(card.session.isSelected(option: 0, in: 0))
        observing.cancel()
    }

    @Test("送出失敗:留著草稿與錯誤,不自動重送;使用者再按才送")
    func failedSendKeepsDraftAndDoesNotResend() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost(questionError: HostServiceError.unexpectedResponse)
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1")])

        await card.tapOption(0)

        #expect(card.failure == .sendFailed)
        #expect(!card.isSending)
        #expect(host.questionAnswers.withLock { $0.count } == 1)
        #expect(card.session.isSelected(option: 0, in: 0))
        observing.cancel()
    }

    @Test("先討論帶已選與說明;取消提問不帶答案;沒有 discuss 能力時先討論不送")
    func discussAndCancelActions() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let (_, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", multi: true)])
        await card.tapOption(0)

        await card.discuss(note: "先聊聊")

        #expect(host.questionAnswers.withLock { $0.first?.action } == .discuss)
        #expect(host.questionAnswers.withLock { $0.first?.note } == "先聊聊")
        #expect(host.questionAnswers.withLock { $0.first?.answers } == [.init(selected: ["甲"])])

        let cancelHost = AgentRequestsModelTests.FakeAgentRequestHost()
        let (_, cancelCard, cancelObserving) = try await Self.makeReady(host: cancelHost, pending: [Self.question("q2", discussAvailable: false)])
        #expect(!cancelCard.offersDiscuss)
        await cancelCard.discuss(note: nil)
        #expect(cancelHost.questionAnswers.withLock { $0.isEmpty })
        await cancelCard.cancel()
        #expect(cancelHost.questionAnswers.withLock { $0.first?.action } == .cancel)
        #expect(cancelHost.questionAnswers.withLock { $0.first?.answers } == [])
        observing.cancel()
        cancelObserving.cancel()
    }

    @Test("同一張卡拿到同一個 model(狀態不因畫面重建而掉)")
    func sameRequestSameModel() async throws {
        let host = AgentRequestsModelTests.FakeAgentRequestHost()
        let (model, card, observing) = try await Self.makeReady(host: host, pending: [Self.question("q1", multi: true)])

        await card.tapOption(0)

        #expect(model.questionCardModel(forRequest: "q1") === card)
        #expect(model.questionCardModel(forRequest: "nope") == nil)
        observing.cancel()
    }
}
