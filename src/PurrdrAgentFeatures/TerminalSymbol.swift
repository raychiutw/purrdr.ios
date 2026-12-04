/// 主機圖示與終端機畫面用的自訂 SF Symbol(asset catalog;Mac 風格視窗加 `>_`)。未知 Agent 的列圖示是系統的 `terminal`(PurrdrCore 看不到這裡)。
public enum TerminalSymbol {
    /// 自訂符號名稱(`terminal.mac.symbolset`)。
    public static let name = "terminal.mac"

    /// 是不是 asset catalog 的自訂符號(要用 `Image(_:)`,不是 `Image(systemName:)`)。
    public static func isCustom(_ symbolName: String) -> Bool {
        symbolName == name
    }
}
