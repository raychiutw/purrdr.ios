import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 請求卡剛出現或換成另一個請求後,短時間內不收回答(#1705),避免手指落在剛換上來的卡片上。
@MainActor
@Suite("請求卡換上來後暫不收回答")
struct AnswerHoldTests {
    /// 手動推進的時鐘:每次等待都停住,由測試指定哪一次到期。
    final class Clock: Sendable {
        private struct State {
            var requested: [Duration] = []
            var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
        }
        private let state = Mutex(State())

        var requested: [Duration] { state.withLock { $0.requested } }
        var sleep: Sleep {
            { duration in
                await withCheckedContinuation { continuation in
                    self.state.withLock {
                        $0.waiting[$0.requested.count] = continuation
                        $0.requested.append(duration)
                    }
                }
            }
        }
        func expire(_ index: Int) { state.withLock { $0.waiting.removeValue(forKey: index) }?.resume() }
        func expireAll() {
            let waiting = state.withLock { state in
                defer { state.waiting = [:] }
                return Array(state.waiting.values)
            }
            for continuation in waiting { continuation.resume() }
        }
    }

    typealias Host = AgentRequestsModelTests.FakeAgentRequestHost
    static let pane = "w1:p6"

    @MainActor
    struct Fixture {
        let host: Host
        let clock: Clock
        let model: AgentRequestsModel
        let observing: Task<Void, Never>

        /// 讓目前停住的等待全部到期。
        func expireHolds(count: Int, releasing requestID: String) async throws {
            try await pollWhile { clock.requested.count < count }
            clock.expireAll()
            try await pollWhile { model.isAnswerHeld(requestID) }
        }
    }

    static func permission(_ id: String) -> HostServiceProtocol.AgentRequest {
        AgentRequestBoardTests.permission(id, pane: pane)
    }

    static func fixture(_ pending: [HostServiceProtocol.AgentRequest]) async throws -> Fixture {
        let host = Host()
        let clock = Clock()
        let model = AgentRequestsModel(host: host, answerHoldSleep: clock.sleep)
        let observing = Task { await model.observe() }
        try await pollWhile { host.subscriptions.withLock({ $0 }) == 0 }
        host.push(.snapshot(pending))
        try await pollWhile { !model.isLive }
        return Fixture(host: host, clock: clock, model: model, observing: observing)
    }

    @Test("剛出現的核准卡:回答不送出;0.7 秒到了就能正常回答")
    func newCardIsHeld() async throws {
        let f = try await Self.fixture([Self.permission("a")])
        defer { f.observing.cancel() }

        #expect(f.model.isAnswerHeld("a"))
        #expect(await f.model.answer(.allowOnce, forPane: Self.pane) == .tooSoon)
        #expect(f.host.answers.withLock { $0.isEmpty })

        try await f.expireHolds(count: 1, releasing: "a")

        #expect(f.clock.requested == [.milliseconds(700)])
        #expect(await f.model.answer(.allowOnce, forPane: Self.pane) == .sent)
    }

    @Test("換成另一個請求:新卡重新擋住")
    func replacedCardIsHeld() async throws {
        let f = try await Self.fixture([Self.permission("a")])
        defer { f.observing.cancel() }
        try await f.expireHolds(count: 1, releasing: "a")

        f.host.push(.opened(Self.permission("b")))
        try await pollWhile { f.model.card(forPane: Self.pane)?.id != "b" }

        #expect(f.model.isAnswerHeld("b"))
        #expect(await f.model.answer(.deny, forPane: Self.pane, requestID: "b") == .tooSoon)
        #expect(f.host.answers.withLock { $0.isEmpty })
    }

    @Test("同一個請求只是更新:不重新計時")
    func updateDoesNotRestart() async throws {
        let f = try await Self.fixture([Self.permission("a")])
        defer { f.observing.cancel() }
        try await f.expireHolds(count: 1, releasing: "a")

        f.host.push(.opened(Self.permission("a")))
        f.host.push(.snapshot([Self.permission("a")]))
        f.host.push(.opened(AgentRequestBoardTests.permission("other", pane: "w1:p9")))
        try await pollWhile { f.model.card(forPane: "w1:p9") == nil }

        #expect(!f.model.isAnswerHeld("a"))
    }

    @Test("蓋住舊卡的請求結束、舊卡回到原位:舊卡重新擋住,先前沒到期的計時不能提早放行")
    func resurfacedCardIsHeldAgain() async throws {
        let f = try await Self.fixture([Self.permission("a")])
        defer { f.observing.cancel() }
        try await pollWhile { f.clock.requested.count < 1 }
        f.host.push(.opened(Self.permission("b")))
        try await pollWhile { f.clock.requested.count < 2 }

        f.host.push(.closed(id: "b", outcome: .answeredOnTerminal))
        try await pollWhile { f.clock.requested.count < 3 }
        // 前兩次的計時放行,並等它們的工作整個跑完再斷言。
        let stale = f.model.holdTimers.filter { $0.key < 3 }.map(\.value)
        #expect(stale.count == 2)
        f.clock.expire(0)
        f.clock.expire(1)
        for timer in stale { await timer.value }

        #expect(f.model.isAnswerHeld("a"))
        try await f.expireHolds(count: 3, releasing: "a")
    }

    @Test("卡在最前面的請求:提問優先於較新的核准,和畫面同一個順序")
    func questionIsInFront() async throws {
        let question = HostServiceProtocol.AgentRequest(
            agentRequestId: "q", kind: .question, paneId: Self.pane, sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Q", options: [.init(label: "甲")], multiSelect: false)]))
        let f = try await Self.fixture([question, Self.permission("a")])
        defer { f.observing.cancel() }

        #expect(f.model.frontCard(forPane: Self.pane)?.id == "q")
        #expect(f.model.card(forPane: Self.pane)?.id == "a")
        f.clock.expireAll()
    }

    @Test("VoiceOver 或切換控制開著:不擋;中途打開也立刻放行")
    func assistiveControlIsNeverHeld() async throws {
        let f = try await Self.fixture([Self.permission("a")])
        defer { f.observing.cancel() }
        #expect(f.model.isAnswerHeld("a"))

        f.model.setAssistiveControlActive(true)

        #expect(!f.model.isAnswerHeld("a"))
        #expect(await f.model.answer(.allowOnce, forPane: Self.pane) == .sent)
        f.clock.expireAll()
    }

    @Test("剛出現的提問卡:點選項不改草稿也不送出,時間到了才行")
    func newQuestionIsHeld() async throws {
        let question = HostServiceProtocol.AgentRequest(
            agentRequestId: "q", kind: .question, paneId: Self.pane, sessionId: "s", openedAt: 1,
            question: .init(questions: [.init(question: "Q", options: [.init(label: "甲"), .init(label: "乙")], multiSelect: false)]))
        let f = try await Self.fixture([question])
        defer { f.observing.cancel() }
        let card = try #require(f.model.questionCardModel(forRequest: "q"))

        #expect(!card.canEdit)
        await card.tapOption(0)
        #expect(await f.model.answerQuestion(.answer, forRequest: "q") == .tooSoon)
        #expect(f.host.questionAnswers.withLock { $0.isEmpty })

        try await f.expireHolds(count: 1, releasing: "q")

        await card.tapOption(0)
        #expect(f.host.questionAnswers.withLock { $0.count } == 1)
    }
}
