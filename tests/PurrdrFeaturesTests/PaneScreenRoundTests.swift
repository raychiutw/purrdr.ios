import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 每輪的 Pane 畫面判讀(#559、#1413):直接打 interface,驗證一輪最多一次 `pane.screen_state`(app 不讀畫面文字)。
@MainActor
@Suite("每輪的 Pane 畫面")
struct PaneScreenRoundTests {
    // MARK: - pane.screen_state:一輪最多一次(#1409)

    struct StateRow: CustomTestStringConvertible, Sendable {
        var name: String
        var declared: [ScreenStateItem]
        var asked: [ScreenStateItem]
        var requests: [[ScreenStateItem]]
        var testDescription: String { name }
    }

    nonisolated static let stateRows: [StateRow] = [
        StateRow(name: "同輪宣告預覽與建議:只送一次,want 合併", declared: [.livePreview, .suggestion], asked: [.suggestion, .livePreview], requests: [[.livePreview, .suggestion]]),
        StateRow(name: "只宣告預覽:只送預覽", declared: [.livePreview], asked: [.livePreview], requests: [[.livePreview]]),
        StateRow(name: "重複宣告同一項:不重複", declared: [.suggestion, .suggestion], asked: [.suggestion, .suggestion], requests: [[.suggestion]]),
        StateRow(name: "沒宣告的項目:第一次要時併進請求", declared: [], asked: [.suggestion], requests: [[.suggestion]]),
        StateRow(name: "請求送出後才要沒宣告的項目:不再送第二次", declared: [.livePreview], asked: [.livePreview, .suggestion], requests: [[.livePreview]]),
        StateRow(name: "沒有人要就不送", declared: [.livePreview, .suggestion], asked: [], requests: []),
    ]

    @Test("同一輪最多一次 pane.screen_state", arguments: stateRows)
    func oneStateRequestPerRound(_ row: StateRow) async {
        var requests: [[ScreenStateItem]] = []
        let round = PaneScreenRound(
            readState: { want in
                requests.append(want)
                return ReportedScreenState(livePreview: .text("p"), suggestion: .text("s"))
            })
        round.declare(row.declared)
        for item in row.asked { _ = await round.screenState(for: item) }
        #expect(requests == row.requests)
        #expect(round.stateReadCount == row.requests.count)
        round.begin()
        #expect(round.stateReadCount == 0)
    }
}
