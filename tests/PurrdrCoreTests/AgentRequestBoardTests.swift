import Foundation
import PurrdrCore
import Testing

/// Agent 請求卡的狀態(#762):誰先答、逾時退回畫面、唯讀與離線不能答、只看能力不看 Agent 種類。
@Suite("Agent 請求看板")
struct AgentRequestBoardTests {
    static func permission(_ id: String, pane: String = "w1:p6") -> HostServiceProtocol.AgentRequest {
        HostServiceProtocol.AgentRequest(
            agentRequestId: id, kind: .permission, paneId: pane, sessionId: "s", openedAt: 1,
            permission: .init(toolName: "Bash", toolInputJson: "{}", options: []))
    }

    @Test("推來新請求:那個 Pane 出現等待中的卡")
    func openedShowsAwaitingCard() {
        var board = AgentRequestBoard()

        board.apply(.opened(Self.permission("a", pane: "w1:p6")))

        let card = board.card(forPane: "w1:p6")
        #expect(card?.id == "a")
        #expect(card?.isAwaiting == true)
        #expect(board.card(forPane: "w1:p7") == nil)
    }

    @Test("訂閱當下的待答清單取代舊的;不在清單裡的等待中卡片視為已結束")
    func snapshotReplacesPending() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("old")))

        board.apply(.snapshot([Self.permission("new", pane: "w2:p1")]))

        #expect(board.card(forPane: "w2:p1")?.isAwaiting == true)
        #expect(board.cards.first { $0.id == "old" }?.resolution == .gone)
    }

    @Test("被 TUI 先答、自己答完或 Agent 自己不等了:卡片立刻從對話收掉,但仍記得這個識別碼", arguments: [
        HostServiceProtocol.AgentRequestOutcome.answeredOnTerminal,
        .answered,
        .gone,
    ])
    func answeredCardIsDismissedButRemembered(outcome: HostServiceProtocol.AgentRequestOutcome) {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))

        board.apply(.closed(id: "a", outcome: outcome))

        #expect(board.card(forPane: "w1:p6") == nil)
        #expect(board.cards.count == 1)
    }

    @Test("沒生效或沒送到的結果:卡片留著說明", arguments: [
        HostServiceProtocol.AgentRequestOutcome.timedOut, .unconfirmed,
    ])
    func unresolvedOutcomesStayVisible(outcome: HostServiceProtocol.AgentRequestOutcome) {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))

        board.apply(.closed(id: "a", outcome: outcome))

        #expect(board.card(forPane: "w1:p6")?.id == "a")
        #expect(board.card(forPane: "w1:p6")?.isAwaiting == false)
    }

    @Test("理由沒送到、別處先答:自己答完(markResolved)後卡片留著")
    func markedResultsStayVisible() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.markResolved("a", as: .deniedReasonNotDelivered)
        #expect(board.card(forPane: "w1:p6")?.resolution == .deniedReasonNotDelivered)

        board.apply(.opened(Self.permission("b", pane: "w2:p1")))
        board.markResolved("b", as: .answeredElsewhere(actual: []))
        #expect(board.card(forPane: "w2:p1")?.id == "b")
    }

    @Test("自己答完收掉的卡:重複或同義的晚到通知(已回答、電腦上答了、不再等)與重送的清單不讓它重新出現")
    func answeredCardStaysGoneOnDuplicateEvents() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.markAnswered("a")
        #expect(board.card(forPane: "w1:p6") == nil)

        board.apply(.closed(id: "a", outcome: .answered))
        board.apply(.closed(id: "a", outcome: .answeredOnTerminal))
        board.apply(.closed(id: "a", outcome: .gone))
        board.apply(.opened(Self.permission("a")))
        board.apply(.snapshot([Self.permission("a")]))

        #expect(board.card(forPane: "w1:p6") == nil)
        #expect(board.cards.count == 1)
    }

    @Test("自己答完後主機卻說逾時或無法確認:答案可能沒生效,卡片升級成要顯示的結果", arguments: [
        (HostServiceProtocol.AgentRequestOutcome.timedOut, AgentRequestResolution.timedOut),
        (.unconfirmed, .unconfirmed),
    ])
    func answeredThenTimedOutResurfaces(outcome: HostServiceProtocol.AgentRequestOutcome, expected: AgentRequestResolution) {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.markAnswered("a")

        board.apply(.closed(id: "a", outcome: outcome))

        #expect(board.card(forPane: "w1:p6")?.resolution == expected)
    }

    @Test("逾時、無法確認:留下說明的卡;已回答與 Agent 不再等的收掉", arguments: [
        (HostServiceProtocol.AgentRequestOutcome.timedOut, true),
        (.unconfirmed, true),
        (.gone, false),
        (.unrecognized, false),
        (.answered, false),
        (.answeredOnTerminal, false),
    ])
    func keepsAnExplanationOnlyWhenTheAnswerMayNotHaveTakenEffect(outcome: HostServiceProtocol.AgentRequestOutcome, expected: Bool) {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))

        board.apply(.closed(id: "a", outcome: outcome))

        #expect(board.cards.first { $0.id == "a" }?.resolution?.showsResult == expected)
    }

    @Test("這支裝置答了但來不及:先留著說明;主機的結束通知先到或後到都一樣", arguments: [true, false])
    func missedAnswerIsExplained(closedArrivesFirst: Bool) {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))

        if closedArrivesFirst { board.apply(.closed(id: "a", outcome: .gone)) }
        board.markAnswerMissed("a")
        if !closedArrivesFirst { board.apply(.closed(id: "a", outcome: .gone)) }

        #expect(board.card(forPane: "w1:p6")?.resolution == .answerMissed)
    }

    @Test("在電腦上答掉後才發現這支裝置來不及:照樣收掉,不說來不及")
    func answeredOnTerminalWinsOverMissed() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.apply(.closed(id: "a", outcome: .answeredOnTerminal))

        board.markAnswerMissed("a")

        #expect(board.card(forPane: "w1:p6") == nil)
    }

    @Test("送出後結果不明、主機說 Agent 不等了:這支裝置答過,說明來不及")
    func unknownOutcomeThenGoneIsExplained() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.markOutcomeUnknown("a")

        board.apply(.closed(id: "a", outcome: .gone))

        #expect(board.card(forPane: "w1:p6")?.resolution == .answerMissed)
    }

    @Test("已經有要說明的結果:晚到的「不再等」不把說明蓋掉")
    func lateGoneKeepsTheExplanation() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.markResolved("a", as: .deniedReasonNotDelivered)

        board.apply(.closed(id: "a", outcome: .gone))

        #expect(board.card(forPane: "w1:p6")?.resolution == .deniedReasonNotDelivered)
    }

    @Test("主機先說不再等、之後才知道這支裝置的回答結果不明:說明來不及,不能悄悄收掉")
    func goneBeforeUnknownOutcomeIsExplained() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.apply(.closed(id: "a", outcome: .gone))

        board.markOutcomeUnknown("a")

        #expect(board.card(forPane: "w1:p6")?.resolution == .answerMissed)
    }

    @Test("還不知道結果時就關掉說明:主機仍在等才重新出現", arguments: [true, false])
    func dismissedUnknownOutcomeReturnsOnlyWhenPending(stillPending: Bool) {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.markOutcomeUnknown("a")

        board.dismiss("a")
        #expect(board.card(forPane: "w1:p6") == nil)
        board.reconcileUnknownOutcomes(pending: stillPending ? [Self.permission("a")] : [])

        #expect(board.card(forPane: "w1:p6")?.isAwaiting == (stillPending ? true : nil))
    }

    @Test("不認得的請求結束通知忽略")
    func closedUnknownIsIgnored() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))

        board.apply(.closed(id: "zzz", outcome: .answeredOnTerminal))

        #expect(board.card(forPane: "w1:p6")?.isAwaiting == true)
    }

    @Test("自己答了就標已回答並收掉;之後移除記錄也不留卡")
    func markAnsweredThenDismiss() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))

        board.markAnswered("a")
        #expect(board.cards.first?.resolution == .answered)
        #expect(board.card(forPane: "w1:p6") == nil)

        board.dismiss("a")
        #expect(board.card(forPane: "w1:p6") == nil)
    }

    @Test("同一個 Pane 有新請求時,卡片是最新那張")
    func latestCardWinsPerPane() {
        var board = AgentRequestBoard()
        board.apply(.opened(Self.permission("a")))
        board.apply(.closed(id: "a", outcome: .answered))
        board.apply(.opened(Self.permission("b")))

        #expect(board.card(forPane: "w1:p6")?.id == "b")
    }

    @Test("結束通知先到、請求還沒推來也不會留下幽靈卡")
    func closedBeforeOpenedLeavesNothing() {
        var board = AgentRequestBoard()

        board.apply(.closed(id: "a", outcome: .gone))

        #expect(board.cards.isEmpty)
    }
}

/// 能不能答只看主機服務的能力、唯讀與連線,不看 Agent 種類(#762「畫面只看能力」)。
@Suite("Agent 請求能不能答")
struct AgentRequestAvailabilityTests {
    @Test("有能力、可寫入、連得上:能答")
    func canAnswer() {
        #expect(AgentRequestAvailability.resolve(requestsAdvertised: true, isReadOnly: false, isOnline: true) == .canAnswer)
    }

    @Test("唯讀裝置不能答")
    func readOnlyCannotAnswer() {
        #expect(AgentRequestAvailability.resolve(requestsAdvertised: true, isReadOnly: true, isOnline: true) == .readOnly)
    }

    @Test("離線不能答(也不排隊)")
    func offlineCannotAnswer() {
        #expect(AgentRequestAvailability.resolve(requestsAdvertised: true, isReadOnly: false, isOnline: false) == .offline)
    }

    @Test("主機服務沒宣告 agent_requests:不支援", arguments: [nil, false] as [Bool?])
    func missingCapabilityIsUnsupported(advertised: Bool?) {
        #expect(AgentRequestAvailability.resolve(requestsAdvertised: advertised, isReadOnly: false, isOnline: true) == .unsupported)
    }

    @Test("離線與唯讀同時成立時先說離線;沒有能力時一律不支援")
    func precedence() {
        #expect(AgentRequestAvailability.resolve(requestsAdvertised: true, isReadOnly: true, isOnline: false) == .offline)
        #expect(AgentRequestAvailability.resolve(requestsAdvertised: nil, isReadOnly: true, isOnline: false) == .unsupported)
    }
}
