#if os(iOS)
import PurrdrCore
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 終端機按鍵填色(`AppSurface.terminalKey*` 的實際系統色)與文字的對比(#921):深色與淺色都解析實際 UIColor,
/// 不寫死 hex;換成別的灰(例如 `systemGray`)會紅。
@Suite
@MainActor
struct TerminalKeyContrastTests {
    private func resolved(_ color: SwiftUI.Color, _ style: UIUserInterfaceStyle) -> ThemeColor {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt8 { UInt8((v * 255).rounded()) }
        return ThemeColor(red: byte(r), green: byte(g), blue: byte(b))
    }

    private let fills: [(String, SwiftUI.Color)] = [
        ("rest", AppSurface.terminalKey), ("pressed", AppSurface.terminalKeyPressed),
        ("locked", AppSurface.terminalKeyLocked), ("lockedPressed", AppSurface.terminalKeyLockedPressed),
    ]

    @Test("主要文字(深色白、淺色黑)對每種按鍵底色 ≥ 4.5:1")
    func primaryTextContrast() {
        for (style, text) in [(UIUserInterfaceStyle.dark, ThemeColor(red: 255, green: 255, blue: 255)),
                              (.light, ThemeColor(red: 0, green: 0, blue: 0))] {
            for (name, fill) in fills {
                let ratio = text.contrastRatio(with: resolved(fill, style))
                #expect(ratio >= 4.5, "\(style.rawValue) \(name) 只有 \(ratio)")
            }
        }
    }

    /// 把 `color` 以它自己的透明度疊在 `base` 上(次要文字在深色是帶透明度的 `secondaryLabel`)。
    private func composited(_ color: SwiftUI.Color, over base: ThemeColor, _ style: UIUserInterfaceStyle) -> ThemeColor {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        func mix(_ c: CGFloat, _ under: UInt8) -> UInt8 { UInt8((c * a * 255 + Double(under) * (1 - a)).rounded()) }
        return ThemeColor(red: mix(r, base.red), green: mix(g, base.green), blue: mix(b, base.blue))
    }

    @Test("停用鍵的次要文字(只出現在 rest 底;讀 `.secondaryText` 本身的值)≥ 4.5:1")
    func secondaryTextContrast() {
        for style in [UIUserInterfaceStyle.dark, .light] {
            let fill = resolved(AppSurface.terminalKey, style)
            let text = composited(.secondaryText, over: fill, style)
            let ratio = text.contrastRatio(with: fill)
            #expect(ratio >= 4.5, "\(style.rawValue) 次要文字只有 \(ratio)")
        }
    }
}
#endif
