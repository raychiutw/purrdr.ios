/// 終端機按鍵列一顆鍵的外觀狀態(#241):停用變暗、按下有底、鎖定用中性填色。
struct TerminalKeyAppearance: Equatable, Sendable {
    /// 文字色：終端機強制深色，`primary` 即白字。
    enum Text: Sendable { case primary, dimmed }
    /// 鍵的底色，由淺到深(全部不透明)。
    enum Fill: Sendable { case rest, pressed, locked, lockedPressed }

    let text: Text
    let fill: Fill

    init(isLocked: Bool, isEnabled: Bool, isPressed: Bool) {
        text = isEnabled ? .primary : .dimmed
        let showsPress = isEnabled && isPressed
        switch (isLocked, showsPress) {
        case (true, true): fill = .lockedPressed
        case (true, false): fill = .locked
        case (false, true): fill = .pressed
        case (false, false): fill = .rest
        }
    }
}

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

    /// 遮擋只涵蓋右側多寬(從終端機右緣算起):`nil` = 整列都擋(按鍵列);鍵盤鈕只擋它佔的那一塊,
    /// 游標不在那塊上方時不必為它上移(#921)。
    func obscuredTrailingWidth(placement: TerminalKeyBarPlacement, keyboardButtonWidth: Double) -> Double? {
        guard placement == .overlay, self == .keyboardButton else { return nil }
        return max(0, keyboardButtonWidth - Self.terminalHorizontalInset)
    }
}
