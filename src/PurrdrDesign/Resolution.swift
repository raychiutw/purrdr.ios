import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// 表格值變成畫面顏色的**唯一入口**(#1594):深淺 × 增加對比 × 一般／elevated × 系統色都在這裡決定。
// 呼叫端只給角色(`PaletteColor`、`SurfaceMark`……),不自己挑外觀、不帶備援值;改表格就一定生效。

/// 解析顏色要看的外觀。
struct Appearance: Hashable, Sendable {
    var dark: Bool
    var highContrast: Bool
    /// 深色 sheet(`userInterfaceLevel == .elevated`)。
    var elevated: Bool

    static let all: [Appearance] = [false, true].flatMap { dark in
        [false, true].flatMap { high in
            [false, true].map { Appearance(dark: dark, highContrast: high, elevated: $0) }
        }
    }
}

/// 一種外觀解析出的結果:表格的色值,或交給系統語意色。
enum ResolvedColor: Hashable, Sendable {
    case rgb(RGB)
    case system(SystemColor)
}

#if canImport(UIKit)
typealias PlatformColor = UIColor
#elseif canImport(AppKit)
typealias PlatformColor = NSColor
#endif

extension Token {
    /// 一種外觀下的平台顏色(含不透明度);`uiColor` 與 macOS 的 `color` 都走這裡。
    func platformColor(_ appearance: Appearance, system: (SystemColor) -> PlatformColor) -> PlatformColor {
        switch resolved(appearance) {
        case .rgb(let value):
            let red = CGFloat(value.red) / 255, green = CGFloat(value.green) / 255, blue = CGFloat(value.blue) / 255
            #if canImport(UIKit)
            return UIColor(red: red, green: green, blue: blue, alpha: fade.value(appearance))
            #else
            return NSColor(srgbRed: red, green: green, blue: blue, alpha: fade.value(appearance))
            #endif
        case .system(let name):
            let color = system(name)
            return fade == .opaque ? color : color.withAlphaComponent(fade.value(appearance))
        }
    }

    func resolved(_ appearance: Appearance) -> ResolvedColor {
        if let systemColor { return .system(systemColor) }
        if appearance.dark, let systemInDarkColor { return .system(systemInDarkColor) }
        let shade = appearance.elevated ? elevatedShade : shade
        return .rgb(appearance.highContrast
            ? (appearance.dark ? shade.darkHighContrast : shade.lightHighContrast)
            : (appearance.dark ? shade.dark : shade.light))
    }

    #if canImport(UIKit)
    var uiColor: UIColor {
        let fade = fade
        // 一律是系統色、又沒有另疊不透明度的直接給系統色本身。
        if let systemColor, fade == .opaque { return systemColor.uiColor }
        return UIColor { traits in
            let appearance = Appearance(
                dark: traits.userInterfaceStyle == .dark, highContrast: traits.accessibilityContrast == .high,
                elevated: traits.userInterfaceLevel == .elevated)
            return platformColor(appearance) { $0.uiColor.resolvedColor(with: traits) }
        }
    }

    var color: Color { Color(uiColor: uiColor) }
    #else
    /// macOS 只給 `swift test` 建置:淺色外觀。
    var color: Color {
        Color(nsColor: platformColor(Appearance(dark: false, highContrast: false, elevated: false), system: \.nsColor))
    }
    #endif
}

extension Opacity {
    func value(_ appearance: Appearance) -> Double {
        appearance.highContrast
            ? (appearance.dark ? darkHighContrast : lightHighContrast)
            : (appearance.dark ? dark : light)
    }
}

#if canImport(UIKit)
extension SystemColor {
    var uiColor: UIColor {
        switch self {
        case .systemGroupedBackground: .systemGroupedBackground
        case .systemBackground: .systemBackground
        case .secondarySystemGroupedBackground: .secondarySystemGroupedBackground
        case .separator: .separator
        case .label: .label
        case .secondaryLabel: .secondaryLabel
        case .orange: .systemOrange
        case .tertiaryFill: .tertiarySystemFill
        case .systemGray: .systemGray
        case .systemGray2: .systemGray2
        case .systemGray3: .systemGray3
        case .systemGray4: .systemGray4
        case .tertiarySystemGroupedBackground: .tertiarySystemGroupedBackground
        }
    }
}
#elseif canImport(AppKit)
extension SystemColor {
    var nsColor: NSColor {
        switch self {
        case .systemGroupedBackground: .windowBackgroundColor
        case .systemBackground: .textBackgroundColor
        case .secondarySystemGroupedBackground: .controlBackgroundColor
        case .separator: .separatorColor
        case .label: .labelColor
        case .secondaryLabel: .secondaryLabelColor
        case .orange: .systemOrange
        case .tertiaryFill: .tertiarySystemFill
        case .systemGray, .systemGray2, .systemGray3, .systemGray4: .systemGray
        case .tertiarySystemGroupedBackground: .underPageBackgroundColor
        }
    }
}
#endif
