import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 隱藏 CLI 狀態列(#1378):純規則表格,與 model 對開關、捲動、畫面列數的接線。
@Suite("終端機:隱藏 CLI 狀態列")
struct TerminalBottomHidingTests {
    typealias Grid = TerminalBottomHiding.Grid

    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let bottomRows: Int?
        let screenRows: Int?
        var hides = true
        /// 畫面量到的目前格數(`viewDidResize`)與已送給主機的格數。
        let measured: Grid?
        let sent: Grid?
        let expected: Int
        var testDescription: String { name }
    }

    static let grid34 = Grid(columns: 100, rows: 34)

    static let rows: [Row] = [
        Row(name: "主機給列數、量到的與送出的格數、主機判讀的列數都一致:略過那幾列", bottomRows: 11, screenRows: 34, measured: grid34, sent: grid34, expected: 11),
        Row(name: "開關關閉:不隱藏", bottomRows: 11, screenRows: 34, hides: false, measured: grid34, sent: grid34, expected: 0),
        Row(name: "舊主機沒給 bottom_rows:不隱藏", bottomRows: nil, screenRows: 34, measured: grid34, sent: grid34, expected: 0),
        Row(name: "主機沒給 screen_rows:不隱藏", bottomRows: 11, screenRows: nil, measured: grid34, sent: grid34, expected: 0),
        Row(name: "送給主機的列數與判讀的不同(手機 30 列):不隱藏", bottomRows: 11, screenRows: 34, measured: Grid(columns: 100, rows: 30), sent: Grid(columns: 100, rows: 30), expected: 0),
        Row(name: "resize 去抖期間(量到 30 列、還沒送出,主機還是 34 列):不隱藏", bottomRows: 11, screenRows: 34, measured: Grid(columns: 100, rows: 30), sent: grid34, expected: 0),
        Row(name: "去抖期間只有欄數變了:也不隱藏", bottomRows: 11, screenRows: 34, measured: Grid(columns: 90, rows: 34), sent: grid34, expected: 0),
        Row(name: "還沒量到格數:不隱藏", bottomRows: 11, screenRows: 34, measured: nil, sent: grid34, expected: 0),
        Row(name: "還沒送給主機:不隱藏", bottomRows: 11, screenRows: 34, measured: grid34, sent: nil, expected: 0),
        Row(name: "列數超過畫面:至少留一列", bottomRows: 40, screenRows: 34, measured: grid34, sent: grid34, expected: 33),
    ]

    @Test("給定列數與開關,略過幾列", arguments: rows)
    func hiddenRows(_ row: Row) {
        let bar = ReportedStatusBar(lines: ["a"], summary: "a", bottomRows: row.bottomRows, screenRows: row.screenRows)
        #expect(TerminalBottomHiding.hiddenRows(statusBar: bar, hides: row.hides, measured: row.measured, sent: row.sent) == row.expected)
    }

    @Test("沒有狀態列:不隱藏")
    func noStatusBar() {
        #expect(TerminalBottomHiding.hiddenRows(statusBar: nil, hides: true, measured: Self.grid34, sent: Self.grid34) == 0)
    }
}

@Suite("終端機:隱藏 CLI 狀態列的 model 接線")
struct TerminalBottomHidingModelTests {
    @MainActor
    static func connectedModel(
        bottomRows: Int? = 11, screenRows: Int? = 34, store: any TerminalStatusBarPreferenceStore = InMemoryTerminalStatusBarPreferenceStore()
    ) async -> PaneTerminalModel {
        let connection = FakeHostConnection()
        let bar = ReportedStatusBar(lines: ["a"], summary: "a", bottomRows: bottomRows, screenRows: screenRows)
        await connection.setScreenState(.claude(statusBar: bar))
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson")
        // 去抖的等待不回來:viewDidResize 之後的格數維持「量到了、還沒送出」,測得到去抖期間。
        let model = PaneTerminalModel(
            client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "t",
            sleep: { _ in for await _ in AsyncStream<Never>.makeStream().stream {} }, statusBarPreferences: store)
        model.viewDidResize(columns: 100, rows: 34)  // 第一次回報就連線並記下送給主機的格數
        await model.refreshStatusBar()
        return model
    }

    @MainActor
    @Test("預設隱藏:主機給列數且畫面列數相同時略過那幾列")
    func hidesByDefault() async {
        let model = await Self.connectedModel()
        #expect(model.hidesCLIStatusBar)
        #expect(model.hiddenBottomRows == 11)
        #expect(model.offersHidingCLIStatusBar)
    }

    @MainActor
    @Test("捏合字級或旋轉造成 resize、還沒送給主機(去抖期間)不隱藏;送出的格數回到判讀的列數又隱藏")
    func resizeInFlight() async {
        let model = await Self.connectedModel()
        #expect(model.hiddenBottomRows == 11)
        model.viewDidResize(columns: 100, rows: 30)
        #expect(model.hiddenBottomRows == 0, "量到 30 列、主機還是 34 列")
        model.viewDidResize(columns: 100, rows: 34)
        #expect(model.hiddenBottomRows == 11, "量到的又等於送出的")
    }

    @MainActor
    @Test("往上捲離開最新:略過的列數不變(歷史每一列在其他捲動位置都看得到,畫面不跳)")
    func scrollingKeepsHiddenRows() async throws {
        let model = await Self.connectedModel()
        try await waitUntil(waitingFor: "連上之後才能捲") { model.isInteractive }
        model.scrollPage(.up, rows: 5)
        #expect(model.isAwayFromLatest)
        #expect(model.hiddenBottomRows == 11)
    }

    @MainActor
    @Test("手機列數與主機判讀時不同:不隱藏")
    func mismatchedRows() async {
        let model = await Self.connectedModel(screenRows: 30)
        #expect(model.hiddenBottomRows == 0)
    }

    @MainActor
    @Test("舊主機沒給 bottom_rows:不隱藏,也不提供開關")
    func oldHost() async {
        let model = await Self.connectedModel(bottomRows: nil, screenRows: nil)
        #expect(model.hiddenBottomRows == 0)
        #expect(!model.offersHidingCLIStatusBar)
    }

    @MainActor
    @Test("關掉開關:不隱藏,並存進偏好;下次打開的畫面沿用")
    func switchPersists() async {
        let store = InMemoryTerminalStatusBarPreferenceStore()
        let model = await Self.connectedModel(store: store)
        model.setHidesCLIStatusBar(false)
        #expect(model.hiddenBottomRows == 0)
        let next = await Self.connectedModel(store: store)
        #expect(!next.hidesCLIStatusBar)
        #expect(next.hiddenBottomRows == 0)
    }
}
