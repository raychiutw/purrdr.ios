/// `pane.read` 回傳的畫面格式。
public enum PaneReadFormat: Sendable, Equatable {
    /// 純文字,自動折行併回一行(herdr 的 `recent_unwrapped`,含最近的歷史,最多 1000 列)。
    case unwrappedText
    /// 純文字(herdr 去掉跳脫序列)。
    case text
    /// 保留 ANSI 跳脫序列(SGR 顏色、dim 等)。
    case ansi
}
