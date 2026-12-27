#if os(iOS)
import PurrdrCore
import PurrdrDesign
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 終端機按鍵填色(表格的 `terminal-key*`,實際系統色)與文字的對比(#921):深色與淺色都解析實際 UIColor,
/// 不寫死 hex;換成別的灰(例如 `systemGray`)會紅。
@Suite
@MainActor
struct TerminalKeyContrastTests {
    /// 解析成指定外觀下的 RGBA(各分量 0…1)。
    private func rgba(_ color: SwiftUI.Color, _ style: UIUserInterfaceStyle) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }

    private func resolved(_ color: SwiftUI.Color, _ style: UIUserInterfaceStyle) -> ThemeColor {
        let c = rgba(color, style)
        func byte(_ v: CGFloat) -> UInt8 { UInt8((v * 255).rounded()) }
        return ThemeColor(red: byte(c.r), green: byte(c.g), blue: byte(c.b))
    }

    private let fills: [(String, SwiftUI.Color)] = [
        ("rest", Color(uiColor: .app(.terminalKey))), ("pressed", Color(uiColor: .app(.terminalKeyPressed))),
        ("locked", Color(uiColor: .app(.terminalKeyLocked))), ("lockedPressed", Color(uiColor: .app(.terminalKeyLockedPressed))),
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

    /// 把 `color` 以它自己的透明度疊在 `base` 上。
    private func composited(_ color: SwiftUI.Color, over base: ThemeColor, _ style: UIUserInterfaceStyle) -> ThemeColor {
        let c = rgba(color, style)
        func mix(_ v: CGFloat, _ under: UInt8) -> UInt8 { UInt8((v * c.a * 255 + Double(under) * (1 - c.a)).rounded()) }
        return ThemeColor(red: mix(c.r, base.red), green: mix(c.g, base.green), blue: mix(c.b, base.blue))
    }

    @Test("停用鍵的字(只出現在 rest 底;讀 `terminal-key-ink-dimmed` 本身的值)≥ 4.5:1")
    func dimmedTextContrast() {
        for style in [UIUserInterfaceStyle.dark, .light] {
            let fill = resolved(Color(uiColor: .app(.terminalKey)), style)
            let text = composited(PaletteColor.terminalKeyInkDimmed.color, over: fill, style)
            let ratio = text.contrastRatio(with: fill)
            #expect(ratio >= 4.5, "\(style.rawValue) 次要文字只有 \(ratio)")
        }
    }
}
#endif
