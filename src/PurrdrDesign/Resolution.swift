import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// 表格值變成畫面顏色的**唯一入口**(#1594):深淺 × 增加對比 × 一般／elevated 都在這裡決定。
// 呼叫端只給名稱,不自己挑外觀、不帶備援值;改表格就一定生效。

/// 解析顏色要看的外觀。
public struct TransitionAppearance: Hashable, Sendable {
    public var dark: Bool
    public var highContrast: Bool
    /// 深色 sheet(`userInterfaceLevel == .elevated`)。
    public var elevated: Bool

    public init(dark: Bool, highContrast: Bool, elevated: Bool) {
        (self.dark, self.highContrast, self.elevated) = (dark, highContrast, elevated)
    }

    public static let all: [TransitionAppearance] = [false, true].flatMap { dark in
        [false, true].flatMap { high in
            [false, true].map { TransitionAppearance(dark: dark, highContrast: high, elevated: $0) }
        }
    }
}

/// 一種外觀解析出的結果:表格的色值,或交給系統語意色。
public enum TransitionResolved: Hashable, Sendable {
    case rgb(TransitionRGB)
    case system(SystemColor)
}

extension TransitionColor {
    public func resolved(_ appearance: TransitionAppearance) -> TransitionResolved {
        if let system { return .system(system) }
        if appearance.dark, let systemInDark { return .system(systemInDark) }
        // 表格缺值是程式錯誤;`TokenResolutionTests` 逐一解析每個 token 的每種外觀。
        guard let shade = appearance.elevated ? elevated : shade else { preconditionFailure("\(name) 沒有色值") }
        let value = appearance.highContrast
            ? (appearance.dark ? shade.darkHighContrast : shade.lightHighContrast)
            : (appearance.dark ? shade.dark : shade.light)
        return .rgb(value)
    }

    /// 只用表格的值、不交給系統色(系統色 token 的約值是不透明的:列按下時的底色要用)。
    public var tableValuesOnly: TransitionColor {
        TransitionColor(
            name: name, role: role, backgrounds: backgrounds, standsOutFrom: standsOutFrom, standsOutMinimum: standsOutMinimum,
            shade: shade, elevated: elevated, system: nil, systemInDark: nil)
    }

    #if canImport(UIKit)
    public var uiColor: UIColor {
        // 一律是系統色的直接給系統色本身。
        if let system { return system.uiColor }
        return UIColor { traits in
            let appearance = TransitionAppearance(
                dark: traits.userInterfaceStyle == .dark, highContrast: traits.accessibilityContrast == .high,
                elevated: traits.userInterfaceLevel == .elevated)
            switch resolved(appearance) {
            case .rgb(let value):
                return UIColor(red: CGFloat(value.red) / 255, green: CGFloat(value.green) / 255, blue: CGFloat(value.blue) / 255, alpha: 1)
            case .system(let system):
                return system.uiColor.resolvedColor(with: traits)
            }
        }
    }

    public var color: Color { Color(uiColor: uiColor) }
    #else
    /// macOS 只給 `swift test` 建置:淺色外觀。
    public var color: Color {
        switch resolved(TransitionAppearance(dark: false, highContrast: false, elevated: false)) {
        case .rgb(let value):
            Color(.sRGB, red: Double(value.red) / 255, green: Double(value.green) / 255, blue: Double(value.blue) / 255, opacity: 1)
        case .system(let system):
            Color(nsColor: system.nsColor)
        }
    }
    #endif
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
        case .green: .systemGreen
        case .tertiaryFill: .tertiarySystemFill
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
        case .green: .systemGreen
        case .tertiaryFill: .tertiarySystemFill
        }
    }
}
#endif
