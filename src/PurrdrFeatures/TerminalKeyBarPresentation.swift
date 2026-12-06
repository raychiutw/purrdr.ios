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

/// 按鍵列的可用狀態(#991):按鍵、貼上與鍵盤鈕共用同一個判斷。按鍵列常駐,
/// 唯讀(或沒連上)的裝置整排一律停用,不另設特例。
enum TerminalKeyBarState {
    static func isEnabled(isInteractive: Bool) -> Bool { isInteractive }
}

/// 終端機畫面的版面常數(單一來源)。
enum TerminalScreenLayout {
    /// 終端機兩側的水平內距。
    static let horizontalInset: Double = 4
}
