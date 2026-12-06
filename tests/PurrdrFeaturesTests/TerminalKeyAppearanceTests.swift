@testable import PurrdrFeatures
import Testing

/// 終端機按鍵列每顆鍵的外觀狀態(#241、hig-audit 11.2、11.3)。
@Suite("終端機按鍵列外觀")
struct TerminalKeyAppearanceTests {
    @Test("可用的一般鍵：主要色文字、實心底(按鍵列不透明,#921)")
    func enabledKeyUsesPrimaryTextAndSolidRestFill() {
        let appearance = TerminalKeyAppearance(isLocked: false, isEnabled: true, isPressed: false)

        #expect(appearance.text == .primary)
        #expect(appearance.fill == .rest)
    }

    @Test("停用時文字變暗")
    func disabledKeyDimsText() {
        let appearance = TerminalKeyAppearance(isLocked: false, isEnabled: false, isPressed: false)

        #expect(appearance.text == .dimmed)
    }

    @Test("按下時有按壓底")
    func pressedKeyShowsPressedFill() {
        let appearance = TerminalKeyAppearance(isLocked: false, isEnabled: true, isPressed: true)

        #expect(appearance.fill == .pressed)
    }

    @Test("鎖定的修飾鍵用中性填色與主要色文字，不是白底黑字")
    func lockedModifierUsesNeutralFill() {
        let appearance = TerminalKeyAppearance(isLocked: true, isEnabled: true, isPressed: false)

        #expect(appearance.fill == .locked)
        #expect(appearance.text == .primary)
    }

    @Test("鎖定中再按下，底色比鎖定更深")
    func pressedLockedModifierShowsStrongerFill() {
        let appearance = TerminalKeyAppearance(isLocked: true, isEnabled: true, isPressed: true)

        #expect(appearance.fill == .lockedPressed)
    }

    @Test("停用時不顯示按壓底，仍是實心底")
    func disabledKeyIgnoresPress() {
        let appearance = TerminalKeyAppearance(isLocked: false, isEnabled: false, isPressed: true)

        #expect(appearance.fill == .rest)
    }

    @Test("鍵盤升起才有完整按鍵列，收起時只剩鍵盤鈕(#921)")
    func presentationFollowsKeyboard() {
        #expect(TerminalKeyBarPresentation(hasInputFocus: true) == .fullBar)
        #expect(TerminalKeyBarPresentation(hasInputFocus: false) == .keyboardButton)
    }

    @Test("Pane 終端機蓋在底部(不佔容器高度),登入 Shell 排進版面(#921)")
    func placementFollowsResizeBehavior() {
        #expect(TerminalKeyBarPlacement(resizesWithKeyboard: false) == .overlay)
        #expect(TerminalKeyBarPlacement(resizesWithKeyboard: true) == .inLayout)
    }

    @Test("蓋在底部的控制都計入遮擋:按鍵列、收起時的鍵盤鈕;排進版面的(登入 Shell)不算")
    func obscuredBottomCoversKeyBarAndKeyboardButton() {
        let full = TerminalKeyBarPresentation.fullBar
        let button = TerminalKeyBarPresentation.keyboardButton
        #expect(full.obscuredBottom(placement: .overlay, keyBarHeight: 56, keyboardButtonHeight: 60) == 56)
        #expect(button.obscuredBottom(placement: .overlay, keyBarHeight: 56, keyboardButtonHeight: 60) == 60)
        #expect(full.obscuredBottom(placement: .inLayout, keyBarHeight: 56, keyboardButtonHeight: 60) == 0)
        #expect(button.obscuredBottom(placement: .inLayout, keyBarHeight: 56, keyboardButtonHeight: 60) == 0)
    }

    @Test("鍵盤鈕只擋右下一塊(扣掉終端機的水平內距);按鍵列整列都擋;排進版面的不擋")
    func obscuredTrailingWidthOnlyForKeyboardButton() {
        let button = TerminalKeyBarPresentation.keyboardButton
        #expect(button.obscuredTrailingWidth(placement: .overlay, keyboardButtonWidth: 72) == 72 - TerminalKeyBarPresentation.terminalHorizontalInset)
        #expect(button.obscuredTrailingWidth(placement: .overlay, keyboardButtonWidth: 0) == 0)
        #expect(button.obscuredTrailingWidth(placement: .inLayout, keyboardButtonWidth: 72) == nil)
        #expect(TerminalKeyBarPresentation.fullBar.obscuredTrailingWidth(placement: .overlay, keyboardButtonWidth: 72) == nil)
    }

    @Test("唯讀(或沒連上)的裝置鍵盤鈕停用;已有焦點時仍能收起鍵盤")
    func keyboardToggleDisabledWhenNotInteractive() {
        typealias P = TerminalKeyBarPresentation
        #expect(P.keyboardToggleEnabled(isInteractive: true, hasInputFocus: false))
        #expect(P.keyboardToggleEnabled(isInteractive: true, hasInputFocus: true))
        #expect(!P.keyboardToggleEnabled(isInteractive: false, hasInputFocus: false))
        #expect(P.keyboardToggleEnabled(isInteractive: false, hasInputFocus: true))
    }
}
