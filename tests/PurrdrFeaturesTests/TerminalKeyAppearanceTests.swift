@testable import PurrdrFeatures
import PurrdrCore
import Testing

/// 終端機按鍵列每顆鍵的外觀狀態(#241、hig-audit 11.2、11.3)。
@Suite("終端機按鍵列外觀")
struct TerminalKeyAppearanceTests {
    @Test("可用的一般鍵：主要色文字、實心底(按鍵列不透明,#921)")
    func enabledKeyUsesPrimaryTextWithoutFill() {
        let appearance = TerminalKeyAppearance(isLocked: false, isEnabled: true, isPressed: false)

        #expect(appearance.text == .primary)
        #expect(appearance.fill == .solid)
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

        #expect(appearance.fill == .solid)
    }

    @Test("鍵盤升起才有完整按鍵列，收起時只剩鍵盤鈕(#921)")
    func presentationFollowsKeyboard() {
        #expect(TerminalKeyBarPresentation(isKeyboardVisible: true) == .fullBar)
        #expect(TerminalKeyBarPresentation(isKeyboardVisible: false) == .keyboardButton)
    }

    /// 按鍵填色(實心系統色)與文字的對比(#921):終端機強制深色,淺色一併驗(系統色在兩種外觀都要夠讀)。
    @Test("鍵面文字對實心、按下、鎖定底色 ≥ 4.5:1(深色與淺色)")
    func keyTextContrast() {
        func color(_ hex: Int) -> ThemeColor {
            ThemeColor(red: UInt8((hex >> 16) & 255), green: UInt8((hex >> 8) & 255), blue: UInt8(hex & 255))
        }
        // (外觀, 主要文字, 次要文字, 各底色) —— 底色是 tertiarySystemGroupedBackground 與 systemGray4／3／2。
        let dark = (primary: color(0xFFFFFF), fills: [0x2C2C2E, 0x3A3A3C, 0x48484A, 0x636366].map(color))
        let light = (primary: color(0x000000), fills: [0xF2F2F7, 0xD1D1D6, 0xC7C7CC, 0xAEAEB2].map(color))
        for fill in dark.fills {
            #expect(dark.primary.contrastRatio(with: fill) >= 4.5, "深色主要文字對 \(fill)")
        }
        for fill in light.fills {
            #expect(light.primary.contrastRatio(with: fill) >= 4.5, "淺色主要文字對 \(fill)")
        }
        // 停用鍵的次要文字只出現在實心底(停用不顯示按壓與鎖定)。
        let darkSecondary = SuggestionFillInContrastTests.composite(color(0xEBEBF5), over: dark.fills[0], opacity: 0.6)
        #expect(darkSecondary.contrastRatio(with: dark.fills[0]) >= 4.5)
        let lightSecondary = AccessibleColors.secondaryTextLight.normal
        #expect(lightSecondary.contrastRatio(with: light.fills[0]) >= 4.5)
    }
}
