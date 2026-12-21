import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 隱藏 CLI 狀態列(#1378):純規則表格,與 model 對開關、捲動、畫面列數的接線。
@Suite("終端機:隱藏 CLI 狀態列")
struct TerminalBottomHidingTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let bottomRows: Int?
        let screenRows: Int?
        var hides = true
        var away = false
        let grid: Int?
        let expected: Int
        var testDescription: String { name }
    }

    static let rows: [Row] = [
        Row(name: "主機給列數、畫面列數相同:略過那幾列", bottomRows: 11, screenRows: 34, grid: 34, expected: 11),
        Row(name: "開關關閉:不隱藏", bottomRows: 11, screenRows: 34, hides: false, grid: 34, expected: 0),
        Row(name: "往上捲離開最新:不隱藏", bottomRows: 11, screenRows: 34, away: true, grid: 34, expected: 0),
        Row(name: "舊主機沒給 bottom_rows:不隱藏", bottomRows: nil, screenRows: 34, grid: 34, expected: 0),
        Row(name: "主機沒給 screen_rows:不隱藏", bottomRows: 11, screenRows: nil, grid: 34, expected: 0),
        Row(name: "畫面列數不符(手機 30 列):不隱藏", bottomRows: 11, screenRows: 34, grid: 30, expected: 0),
        Row(name: "手機還沒量到列數:不隱藏", bottomRows: 11, screenRows: 34, grid: nil, expected: 0),
        Row(name: "列數超過畫面:至少留一列", bottomRows: 40, screenRows: 34, grid: 34, expected: 33),
    ]

    @Test("給定列數與開關,略過幾列", arguments: rows)
    func hiddenRows(_ row: Row) {
        let bar = ReportedStatusBar(lines: ["a"], summary: "a", bottomRows: row.bottomRows, screenRows: row.screenRows)
        #expect(
            TerminalBottomHiding.hiddenRows(statusBar: bar, hides: row.hides, isAwayFromLatest: row.away, gridRows: row.grid)
                == row.expected)
    }

    @Test("沒有狀態列:不隱藏")
    func noStatusBar() {
        #expect(TerminalBottomHiding.hiddenRows(statusBar: nil, hides: true, isAwayFromLatest: false, gridRows: 34) == 0)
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
        let model = PaneTerminalModel(
            client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "t", statusBarPreferences: store)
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
