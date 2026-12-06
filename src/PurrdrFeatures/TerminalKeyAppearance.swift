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

/// 按鍵列的呈現(#921):鍵盤升起才有完整按鍵列,收起時只剩右下角一顆鍵盤鈕。
enum TerminalKeyBarPresentation: Equatable, Sendable {
    case fullBar, keyboardButton

    init(isKeyboardVisible: Bool) {
        self = isKeyboardVisible ? .fullBar : .keyboardButton
    }

    /// 蓋在終端機底部、會擋住游標的控制高度(#921):Pane 終端機(`overlays`)的按鍵列或右下鍵盤鈕;
    /// 登入 Shell 的按鍵列在版面裡、不算。
    func obscuredBottom(overlays: Bool, keyBarHeight: Double, keyboardButtonHeight: Double) -> Double {
        guard overlays else { return 0 }
        switch self {
        case .fullBar: return keyBarHeight
        case .keyboardButton: return keyboardButtonHeight
        }
    }
}
