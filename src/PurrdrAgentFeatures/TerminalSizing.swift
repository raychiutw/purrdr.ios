import PurrdrCore

/// 終端機畫面的格數由誰決定(purrdr.host#ADR-0042)。
public enum TerminalSizing: Sendable, Equatable {
    /// 手機持有:以手機的格數接上、跟著畫面改尺寸(herdr 的 Pane;主機宣告 `agent_terminal_fit` 的來源終端機)。
    case deviceOwned
    /// 來源持有:照來源終端機的欄列數畫,看與輸入都不要求改尺寸(舊主機的來源終端機、唯讀裝置、尺寸被電腦或別的手機改掉時)。
    case sourceOwned
}

/// 終端機的欄列數。
public struct TerminalGrid: Equatable, Sendable {
    public var columns: Int
    public var rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }
}

extension TerminalGrid {
    /// 這個大小放得下幾欄幾列(與模擬器同樣無條件捨去)。
    public static func fitting(width: Double, height: Double, cellWidth: Double, cellHeight: Double) -> TerminalGrid {
        guard cellWidth > 0, cellHeight > 0 else { return TerminalGrid(columns: 0, rows: 0) }
        return TerminalGrid(columns: Int(max(width, 0) / cellWidth), rows: Int(max(height, 0) / cellHeight))
    }
}

/// 畫面上的一個點是第幾欄第幾列(0 起算)。`x`、`y` 是相對可視範圍左上角的位置。
public struct TerminalCellPosition: Equatable, Sendable {
    public let column: Int
    public let row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }

    public init(x: Double, y: Double, cellWidth: Double, cellHeight: Double) {
        self.init(column: Int(max(x, 0) / max(cellWidth, 1)), row: Int(max(y, 0) / max(cellHeight, 1)))
    }
}

/// 手機依序要過、畫面還沒跟上的格數。畫面的格數是哪一種由它判定。
struct AskedTerminalSizes {
    enum Verdict {
        /// 最後要的那一個。
        case current
        /// 之前要過、還沒跟上:過渡期,維持原樣。
        case behind
        /// 沒要過:別處改了尺寸。
        case elsewhere
    }

    /// 上限同主機記的要過的格數。
    private static let maximum = 16
    private var grids: [TerminalGrid] = []

    mutating func ask(_ grid: TerminalGrid) {
        grids.append(grid)
        if grids.count > Self.maximum { grids.removeFirst() }
    }

    mutating func verdict(of grid: TerminalGrid) -> Verdict {
        // 依要的順序跟上:比它早要的已經過去,之後再出現就是別處改的。
        guard let index = grids.firstIndex(of: grid) else {
            grids.removeFirst(max(grids.count - 1, 0))
            return .elsewhere
        }
        grids.removeFirst(index)
        return grid == grids.last ? .current : .behind
    }
}

/// 可能是其他對話來源的終端機 model。
@MainActor
public protocol SourceSizedTerminal: AnyObject {
    /// 是不是來源的終端機:認同一個 Agent、不代答程式的查詢。和尺寸由誰決定無關。
    var isSourceTerminal: Bool { get }
    var sizing: TerminalSizing { get }
    /// 畫面回報模擬器目前的模式。
    func setTerminalModes(alternateScreen: Bool, mouseReporting: Bool)
    /// 來源持有尺寸時,格數改變會在那批輸出交給畫面之前呼叫(`nil` 是換回手機持有);要在 `attach` 之前登記。
    func attachSourceGrid(_ renderer: @escaping (TerminalGrid?) -> Void)
    /// 畫面在的期間跟著主機的 Agent 清單,確認打字的對象還是同一個 Agent。
    func watchSourceAgent() async
}

/// 首次打開來源終端機時記下的 Agent。主機的 pane id 是來源分頁格位的雜湊,同一格可以換成別的對話,
/// 所以接回與繼續打字都要比對 session;沒有 session 就記「沒有」,改比種類與工作資料夾(標題會自己變,不比)。
public struct SourceAgentPin: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case same, replaced, gone
        /// 來源沒開:清單上沒有終端機能力,無從判斷是不是同一個。
        case unavailable
        /// 記下的 session 暫時不見:還不能判,期間不送出。
        case unconfirmed
    }

    private let kind: String
    private let cwd: String?
    private var session: AgentSessionReference?

    public init(_ agent: Agent) {
        kind = agent.kind
        cwd = agent.cwd
        session = agent.session
    }

    public func verdict(_ agent: Agent?) -> Verdict {
        guard let agent else { return .gone }
        guard agent.source?.capabilities.contains(.terminal) == true else { return .unavailable }
        guard agent.kind == kind else { return .replaced }
        guard let session else { return agent.session == nil && agent.cwd == cwd ? .same : .replaced }
        guard let current = agent.session else { return .unconfirmed }
        return current == session ? .same : .replaced
    }

    /// 只在連著的時候呼叫:開啟時還沒有 session、看著它出現,是同一個對話;沒看著的期間出現的無法證明。
    public mutating func adoptSession(from agent: Agent?) {
        guard session == nil, let agent, agent.kind == kind, agent.cwd == cwd,
              agent.source?.capabilities.contains(.terminal) == true else { return }
        session = agent.session
    }
}
