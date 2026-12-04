import PurrdrCore
import SwiftUI

/// 頁內按鈕的種類(spec #862、ADR-0025):主要與破壞性是實心,次要與破壞性次要是沒有底色的文字按鈕。
enum InlineButtonKind: CaseIterable, Sendable {
    case primary, secondary, destructive, destructiveSecondary

    /// 實心(系統 `.borderedProminent` 膠囊);否則是系統 `.borderless` 文字按鈕。
    var hasFill: Bool { self == .primary || self == .destructive }

    /// 破壞性樣式對應的 `ButtonRole`;呼叫端的 `Button(role:)` 要與它一致。
    var role: ButtonRole? { self == .destructive || self == .destructiveSecondary ? .destructive : nil }
}

/// 頁內按鈕的尺寸:標準 50pt、最小寬 200pt;小型約 34pt,只用在卡片與程式碼區塊內的小工具。
enum InlineButtonSize: Sendable {
    case standard, compact

    var height: CGFloat { self == .standard ? 50 : 34 }
    var minWidth: CGFloat { self == .standard ? 200 : 0 }

    /// 可點範圍的最小邊長(HIG 觸控目標 44pt)。
    var hitTarget: CGFloat { max(height, 44) }

    /// 可點範圍相對外觀向外擴的距離(單邊);外觀不變。
    var hitOutset: CGFloat { (hitTarget - height) / 2 }
}

/// 頁內按鈕的間距(spec #862):並列的按鈕 12pt;文字按鈕與相鄰的無邊框元件(說明文字、連結)至少 24pt。
enum InlineButtonSpacing {
    static let betweenButtons: CGFloat = 12
    static let textToPlain: CGFloat = 24
}

extension AccessibleColors {
    /// 文字按鈕(次要)的主色字:對深色四層背景與淺色頁面、卡片都 ≥ 4.5:1;增加對比用更深／更亮的值。
    static let inlineButtonText = ContrastPalette(
        light: ThemeColor(red: 0x0B, green: 0x7A, blue: 0x5C),
        dark: ThemeColor(red: 0x3C, green: 0xCF, blue: 0x9E),
        lightHighContrast: ThemeColor(red: 0x07, green: 0x5C, blue: 0x45),
        darkHighContrast: ThemeColor(red: 0x7F, green: 0xE3, blue: 0xC1)
    )

    /// 文字按鈕(警告)的紅字。
    static let destructiveButtonText = ContrastPalette(
        light: ThemeColor(red: 0xD7, green: 0x00, blue: 0x15),
        dark: ThemeColor(red: 0xFF, green: 0x8A, blue: 0x82),
        lightHighContrast: ThemeColor(red: 0x9C, green: 0x00, blue: 0x10),
        darkHighContrast: ThemeColor(red: 0xFF, green: 0xB4, blue: 0xAE)
    )

    /// 破壞性按鈕的紅色實心底。
    static let destructiveButtonFill = ContrastPalette(
        light: ThemeColor(red: 0xD7, green: 0x00, blue: 0x15),
        dark: ThemeColor(red: 0xFF, green: 0x8A, blue: 0x82),
        lightHighContrast: ThemeColor(red: 0x9C, green: 0x00, blue: 0x10),
        darkHighContrast: ThemeColor(red: 0xFF, green: 0xB4, blue: 0xAE)
    )

    /// 紅色實心底上的字:淺色白字、深色黑字。
    static let onDestructiveButtonFill = ContrastPalette(
        light: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF),
        dark: ThemeColor(red: 0x00, green: 0x00, blue: 0x00),
        lightHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF),
        darkHighContrast: ThemeColor(red: 0x00, green: 0x00, blue: 0x00)
    )
}

extension ContrastPalette {
    /// 依深淺色與增加對比取值。
    func value(isDark: Bool, highContrast: Bool) -> ThemeColor {
        switch (isDark, highContrast) {
        case (false, false): light
        case (true, false): dark
        case (false, true): lightHighContrast
        case (true, true): darkHighContrast
        }
    }
}

/// 頁內按鈕外觀的純規則(可單元測試)。
enum InlineButtonAppearance {
    private static let lightBackgrounds = [
        ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), ThemeColor(red: 0xF2, green: 0xF2, blue: 0xF7),
        ThemeColor(red: 0xEF, green: 0xEF, blue: 0xF0),
    ]
    private static let lightHighContrastBackgrounds = [
        ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), ThemeColor(red: 0xEB, green: 0xEB, blue: 0xF0),
        ThemeColor(red: 0xEF, green: 0xEF, blue: 0xF0),
    ]
    private static let darkBackgrounds = [
        ThemeColor(red: 0x00, green: 0x00, blue: 0x00), ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
        ThemeColor(red: 0x2C, green: 0x2C, blue: 0x2E), ThemeColor(red: 0x3A, green: 0x3A, blue: 0x3C),
    ]
    private static let darkHighContrastBackgrounds = [
        ThemeColor(red: 0x00, green: 0x00, blue: 0x00), ThemeColor(red: 0x24, green: 0x24, blue: 0x26),
        ThemeColor(red: 0x36, green: 0x36, blue: 0x38), ThemeColor(red: 0x44, green: 0x44, blue: 0x46),
    ]

    /// 文字按鈕的字色;實心回 `nil`。主機主題色對各背景不到 4.5:1 就退回預設主色。
    static func textColor(kind: InlineButtonKind, isDark: Bool, highContrast: Bool, hostTint: ThemeColor?) -> ThemeColor? {
        switch kind {
        case .primary, .destructive:
            return nil
        case .destructiveSecondary:
            return AccessibleColors.destructiveButtonText.value(isDark: isDark, highContrast: highContrast)
        case .secondary:
            let defaultTint = AccessibleColors.inlineButtonText.value(isDark: isDark, highContrast: highContrast)
            guard let hostTint, isReadable(hostTint, isDark: isDark, highContrast: highContrast) else { return defaultTint }
            return hostTint
        }
    }

    private static func isReadable(_ color: ThemeColor, isDark: Bool, highContrast: Bool) -> Bool {
        let backgrounds = switch (isDark, highContrast) {
        case (false, false): lightBackgrounds
        case (true, false): darkBackgrounds
        case (false, true): lightHighContrastBackgrounds
        case (true, true): darkHighContrastBackgrounds
        }
        return backgrounds.allSatisfy { color.contrastRatio(with: $0) >= 4.5 }
    }
}

/// 頁內按鈕:文字按鈕用系統 `.borderless`,實心用系統 `.borderedProminent` 膠囊,按下與按鈕形狀都交給系統。
/// 停用的實心沿用中性灰外觀(#812);進行中的轉圈與改字由呼叫端放進 label。
private struct InlineButtonModifier: ViewModifier {
    let kind: InlineButtonKind
    let size: InlineButtonSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.hostTheme) private var hostTheme

    func body(content: Content) -> some View {
        if kind.hasFill {
            solid(content)
        } else {
            text(content)
        }
    }

    @ViewBuilder
    private func solid(_ content: Content) -> some View {
        if isEnabled {
            let isDestructive = kind == .destructive
            let fill: AnyShapeStyle = isDestructive
                ? AnyShapeStyle(AccessibleColors.destructiveButtonFill.color) : AnyShapeStyle(ProminentFillStyle())
            let onFill: AnyShapeStyle = isDestructive
                ? AnyShapeStyle(AccessibleColors.onDestructiveButtonFill.color) : AnyShapeStyle(OnProminentFillStyle())
            sized(content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(fill).foregroundStyle(onFill))
        } else {
            sized(content.buttonStyle(DisabledProminentButtonStyle(minHeight: size.height)))
        }
    }

    private func text(_ content: Content) -> some View {
        let hostTint = hostTheme?.app(ThemeAppearance(colorScheme))?.tint
        let resolved = InlineButtonAppearance.textColor(
            kind: kind, isDark: colorScheme == .dark, highContrast: contrast == .increased, hostTint: hostTint)
        let tint = resolved.map(Color.init) ?? Color.accentColor
        return sized(content.buttonStyle(.borderless).tint(tint))
    }

    @ViewBuilder
    private func sized(_ content: some View) -> some View {
        switch size {
        case .standard:
            content.controlSize(.large).buttonSizing(.flexible).frame(minWidth: size.minWidth)
        case .compact:
            content.controlSize(.regular).buttonSizing(.fitted).font(.subheadline)
                .frame(minWidth: size.hitTarget, minHeight: size.hitTarget)
                .contentShape(.interaction, Rectangle())
        }
    }
}

extension View {
    /// 頁內按鈕:`kind` 決定實心或文字與顏色,`size` 決定標準(50pt)或小型(約 34pt)。
    func inlineButton(_ kind: InlineButtonKind, size: InlineButtonSize = .standard) -> some View {
        modifier(InlineButtonModifier(kind: kind, size: size))
    }

    /// 主要按鈕(主色實心);一頁最多一顆。
    func primaryInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.primary, size: size) }

    /// 次要按鈕(主色文字,沒有底色)。
    func secondaryInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.secondary, size: size) }

    /// 破壞性按鈕(紅色實心),用在確認後真的會刪東西的動作;`Button` 要帶 `role: .destructive`。
    func destructiveInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.destructive, size: size) }

    /// 破壞性次要按鈕(紅字,沒有底色),用在警告性質的次要動作(例如登出);`Button` 要帶 `role: .destructive`。
    func destructiveSecondaryInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.destructiveSecondary, size: size) }
}
