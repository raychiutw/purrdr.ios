/// 終端機圖示的唯一定義:asset catalog 裡的自訂 SF Symbol(Mac 風格視窗加 `>_`)。
public enum TerminalSymbol {
    /// 自訂符號名稱(`terminal.mac.symbolset`)。
    public static let name = "terminal.mac"

    /// 是不是 asset catalog 的自訂符號(要用 `Image(_:)`,不是 `Image(systemName:)`)。
    public static func isCustom(_ symbolName: String) -> Bool {
        symbolName == name
    }
}
