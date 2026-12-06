// 終端機按鍵列的放置與呈現規則(#921)。純邏輯,畫面在 `PaneTerminalView.swift`。

/// 按鍵列放在哪裡(#921):Pane 終端機蓋在終端機底部(不佔容器高度、鍵盤升降不改格數),
/// 登入 Shell 本來就跟容器(鍵盤)改格數,留在版面裡。
enum TerminalKeyBarPlacement: Equatable, Sendable {
    case overlay, inLayout

    init(resizesWithKeyboard: Bool) {
        self = resizesWithKeyboard ? .inLayout : .overlay
    }
}

/// 按鍵列的呈現(#921):終端機有輸入焦點才有完整按鍵列,收起時只剩右下角一顆鍵盤鈕。
enum TerminalKeyBarPresentation: Equatable, Sendable {
    case fullBar, keyboardButton

    /// 終端機兩側的水平內距(`TerminalSessionView` 的 `.padding(.horizontal)` 用同一個值)。
    static let terminalHorizontalInset: Double = 4

    init(hasInputFocus: Bool) {
        self = hasInputFocus ? .fullBar : .keyboardButton
    }

    /// 蓋在終端機底部、會擋住游標的控制高度(#921):Pane 終端機(`.overlay`)的按鍵列或右下鍵盤鈕;
    /// 登入 Shell 的按鍵列與鍵盤鈕都在版面裡、不算。
    func obscuredBottom(placement: TerminalKeyBarPlacement, keyBarHeight: Double, keyboardButtonHeight: Double) -> Double {
        guard placement == .overlay else { return 0 }
        switch self {
        case .fullBar: return keyBarHeight
        case .keyboardButton: return keyboardButtonHeight
        }
    }

    /// 鍵盤鈕能不能按:唯讀(或還沒連上)的裝置不能輸入,鍵盤鈕停用(同按鍵列的鍵);但已經有焦點時要能收起鍵盤。
    static func keyboardToggleEnabled(isInteractive: Bool, hasInputFocus: Bool) -> Bool {
        isInteractive || hasInputFocus
    }

    /// 遮擋只涵蓋右側多寬(從終端機右緣算起):`nil` = 整列都擋(按鍵列);鍵盤鈕只擋它佔的那一塊,
    /// 游標不在那塊上方時不必為它上移(#921)。
    func obscuredTrailingWidth(placement: TerminalKeyBarPlacement, keyboardButtonWidth: Double) -> Double? {
        guard placement == .overlay, self == .keyboardButton else { return nil }
        return max(0, keyboardButtonWidth - Self.terminalHorizontalInset)
    }
}
