/// 終端機畫面的格數由誰決定(purrdr.host#ADR-0042)。
public enum TerminalSizing: Sendable, Equatable {
    /// 手機持有:以手機的格數接上、跟著畫面改尺寸(herdr 的 Pane)。
    case deviceOwned
    /// 來源持有:照來源終端機的欄列數畫,看與輸入都不要求改尺寸。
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

/// 可能由來源持有尺寸的終端機 model。
@MainActor
public protocol SourceSizedTerminal: AnyObject {
    var sizing: TerminalSizing { get }
    /// 來源持有尺寸時,格數改變會在那批輸出交給畫面之前呼叫;要在 `attach` 之前登記。
    func attachSourceGrid(_ renderer: @escaping (TerminalGrid) -> Void)
}
