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

    @Test("Pane 終端機蓋在底部(不佔容器高度),登入 Shell 排進版面(#921)")
    func placementFollowsResizeBehavior() {
        #expect(TerminalKeyBarPlacement(resizesWithKeyboard: false) == .overlay)
        #expect(TerminalKeyBarPlacement(resizesWithKeyboard: true) == .inLayout)
    }

    @Test("按鍵列常駐(#991):蓋在底部的(Pane)整列計入遮擋、不分鍵盤升起或收起;排進版面的(登入 Shell)不算")
    func obscuredBottomIsKeyBarHeightWhenOverlay() {
        #expect(TerminalKeyBarPlacement.overlay.obscuredBottom(keyBarHeight: 56) == 56)
        #expect(TerminalKeyBarPlacement.inLayout.obscuredBottom(keyBarHeight: 56) == 0)
        #expect(TerminalKeyBarPlacement.overlay.obscuredBottom(keyBarHeight: 0) == 0)
    }

    @Test("唯讀(或沒連上)時整排按鍵列停用,可輸入時可用(#991);按鍵、貼上、鍵盤鈕共用同一個判斷")
    func keyBarEnablementFollowsInteractivity() {
        #expect(TerminalKeyBarState.isEnabled(isInteractive: true))
        #expect(!TerminalKeyBarState.isEnabled(isInteractive: false))
    }

    @Test("終端機兩側內距是具名常數(單一來源)")
    func horizontalInsetIsNamed() {
        #expect(TerminalScreenLayout.horizontalInset == 4)
    }
}
