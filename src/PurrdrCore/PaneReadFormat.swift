/// `pane.read` 回傳的畫面格式。
public enum PaneReadFormat: Sendable, Equatable {
    /// 純文字,自動折行併回一行(herdr 的 `recent_unwrapped`,含最近的歷史,最多 1000 列)。
    case unwrappedText
    /// 純文字(herdr 去掉跳脫序列)。
    case text
    /// 保留 ANSI 跳脫序列(SGR 顏色、dim 等)。
    case ansi

    /// `pane.read` 要讀哪一份:「不折行」的格式同時決定讀最近的輸出(含歷史),其他格式讀目前畫面。
    package var source: HostServiceProtocol.PaneReadSource { self == .unwrappedText ? .recentUnwrapped : .visible }
}
