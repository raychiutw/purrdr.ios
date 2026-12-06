// 終端機按鍵列的放置規則(#921、#991)。純邏輯,畫面在 `PaneTerminalView.swift`。

/// 按鍵列放在哪裡:Pane 終端機蓋在終端機底部(不佔容器高度、鍵盤升降不改格數),
/// 登入 Shell 本來就跟容器(鍵盤)改格數,留在版面裡。按鍵列常駐(#991),不分鍵盤升起或收起。
enum TerminalKeyBarPlacement: Equatable, Sendable {
    case overlay, inLayout

    init(resizesWithKeyboard: Bool) {
        self = resizesWithKeyboard ? .inLayout : .overlay
    }

    /// 蓋在終端機底部、會擋住游標的按鍵列高度:Pane 終端機(`.overlay`)整列都算,
    /// 鍵盤收起時也一樣(按鍵列常駐);登入 Shell 的按鍵列在版面裡、不算。
    func obscuredBottom(keyBarHeight: Double) -> Double {
        self == .overlay ? keyBarHeight : 0
    }
}
