import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 每輪的 Pane 畫面(#559):直接打 interface,以表格驗證「這輪的需求 → 讀幾次、哪種格式」。
@MainActor
@Suite("每輪的 Pane 畫面")
struct PaneScreenRoundTests {
    /// 記錄每次讀取格式的假讀取;`failures` 是前幾次丟的錯。
    @MainActor final class Reader {
        var formats: [PaneReadFormat] = []
        var failures: [any Error] = []
        let text = "menu line\n"

        func read(_ format: PaneReadFormat) async throws -> String {
            formats.append(format)
            if !failures.isEmpty { throw failures.removeFirst() }
            return text
        }
    }

    struct Row: CustomTestStringConvertible, Sendable {
        var name: String
        var needs: [PaneScreenRound.Need]
        var reads: [PaneReadFormat]
        var testDescription: String { name }
    }

    nonisolated static let rows: [Row] = [
        Row(
            name: "提示、面板、背景 agents 窗格共用一次純文字",
            needs: [.prompt, .panel, .agentsPane], reads: [.text]),
        Row(
            name: "權限模式切換後的確認每次都重讀(明列的例外)",
            needs: [.permissionModeVerify, .permissionModeVerify, .permissionModeVerify], reads: [.text, .text, .text]),
        Row(name: "確認讀過的畫面也算這輪已讀", needs: [.permissionModeVerify, .panel], reads: [.text]),
        Row(name: "沒有任何需求就不讀", needs: [], reads: []),
    ]

    @Test("需求 → 讀幾次、哪種格式", arguments: rows)
    func readsPerRound(_ row: Row) async {
        let reader = Reader()
        let round = PaneScreenRound(read: { try await reader.read($0) })
        for need in row.needs { _ = await round.screen(for: need) }
        #expect(reader.formats == row.reads)
        #expect(round.readCount == row.reads.count)
    }

    @Test("新的一輪重新讀")
    func beginStartsNewRound() async {
        let reader = Reader()
        let round = PaneScreenRound(read: { try await reader.read($0) })
        _ = await round.screen(for: .prompt)
        round.begin()
        _ = await round.screen(for: .prompt)
        #expect(reader.formats == [.text, .text])
    }

    @Test("讀不到不快取:同一輪下一個需求再試一次")
    func failureIsNotCached() async {
        let reader = Reader()
        reader.failures = [HerdrError.deadlineExceeded]
        let round = PaneScreenRound(read: { try await reader.read($0) })
        let first = await round.screen(for: .prompt)
        let second = await round.screen(for: .panel)
        #expect(first == nil)
        #expect(second == reader.text)
        #expect(reader.formats == [.text, .text])
    }

    @Test("pane 已不存在(pane_not_found):同一輪不再為其他需求重試,下一輪才再讀")
    func paneNotFoundIsCachedForTheRound() async {
        let reader = Reader()
        reader.failures = [HerdrError.herdr(code: "pane_not_found", message: "pane_not_found")]
        let round = PaneScreenRound(read: { try await reader.read($0) })
        let first = await round.screen(for: .prompt)
        let second = await round.screen(for: .panel)
        let third = await round.screen(for: .agentsPane)
        #expect(first == nil)
        #expect(second == nil)
        #expect(third == nil)
        #expect(reader.formats == [.text])
        round.begin()
        #expect(await round.screen(for: .prompt) == reader.text)
        #expect(reader.formats == [.text, .text])
    }

    @Test("主機服務太舊:記下說明,讀得到就拿掉")
    func updateRequiredIsReported() async {
        let reader = Reader()
        reader.failures = [HostServiceError.hostServiceUpdateRequired(.paneRead, installedVersion: "0.6.0")]
        let round = PaneScreenRound(read: { try await reader.read($0) })
        _ = await round.screen(for: .prompt)
        #expect(round.updateRequiredMessage != nil)
        _ = await round.screen(for: .prompt)
        #expect(round.updateRequiredMessage == nil)
    }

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
        let reader = Reader()
        var requests: [[ScreenStateItem]] = []
        let round = PaneScreenRound(
            read: { try await reader.read($0) },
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
