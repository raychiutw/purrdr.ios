import PurrdrCore
import SwiftUI

/// 頁內按鈕的種類(spec #848、ADR-0025):主要與破壞性是實心,次要與破壞性次要是淡底。
enum InlineButtonKind: CaseIterable, Sendable {
    case primary, secondary, destructive, destructiveSecondary
}

/// 頁內按鈕的尺寸:標準 50pt、最小寬 200pt;小型 34pt,只用在卡片與程式碼區塊內的小工具。
enum InlineButtonSize: Sendable {
    case standard, compact

    var height: CGFloat { self == .standard ? 50 : 34 }
    var minWidth: CGFloat { self == .standard ? 200 : 0 }
    var horizontalPadding: CGFloat { self == .standard ? 24 : 14 }
}

/// 淡底的不透明度:主色淺色 12%、深色 16%;紅色淺色 10%、深色 16%(對比見 `InlineButtonColorsTests`)。
enum InlineButtonFill {
    static func softAccentOpacity(isDark: Bool) -> Double { isDark ? 0.16 : 0.12 }
    static func softDestructiveOpacity(isDark: Bool) -> Double { isDark ? 0.16 : 0.10 }
}

extension AccessibleColors {
    /// 次要按鈕(主色淡底)上的字:淺色高對比主色,深色主色。
    static let secondaryButtonText = ContrastPalette(
        light: ThemeColor(red: 0x07, green: 0x5C, blue: 0x45),
        dark: ThemeColor(red: 0x3C, green: 0xCF, blue: 0x9E),
        lightHighContrast: ThemeColor(red: 0x07, green: 0x5C, blue: 0x45),
        darkHighContrast: ThemeColor(red: 0x5D, green: 0xE0, blue: 0xB3)
    )

    /// 破壞性按鈕的紅色實心底,也是破壞性次要按鈕淡底的底色。
    static let destructiveButtonFill = ContrastPalette(
        light: ThemeColor(red: 0xD7, green: 0x00, blue: 0x15),
        dark: ThemeColor(red: 0xFF, green: 0x8A, blue: 0x82),
        lightHighContrast: ThemeColor(red: 0xA5, green: 0x00, blue: 0x11),
        darkHighContrast: ThemeColor(red: 0xFF, green: 0x8A, blue: 0x82)
    )

    /// 紅色實心底上的字:淺色白字、深色黑字。
    static let onDestructiveButtonFill = ContrastPalette(
        light: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF),
        dark: ThemeColor(red: 0x00, green: 0x00, blue: 0x00),
        lightHighContrast: ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF),
        darkHighContrast: ThemeColor(red: 0x00, green: 0x00, blue: 0x00)
    )

    /// 破壞性次要按鈕(紅色淡底)上的字。
    static let destructiveButtonSoftText = ContrastPalette(
        light: ThemeColor(red: 0x9C, green: 0x00, blue: 0x10),
        dark: ThemeColor(red: 0xFF, green: 0x8A, blue: 0x82),
        lightHighContrast: ThemeColor(red: 0x9C, green: 0x00, blue: 0x10),
        darkHighContrast: ThemeColor(red: 0xFF, green: 0xD3, blue: 0xCF)
    )
}

/// 按鈕底色:主要跟主色填色規則(有主機主題用主題填色),破壞性用紅色,淡底疊不透明度。
private struct InlineButtonFillStyle: ShapeStyle {
    let kind: InlineButtonKind

    func resolve(in environment: EnvironmentValues) -> Color {
        let isDark = environment.colorScheme == .dark
        switch kind {
        case .primary:
            return ProminentFillStyle().resolve(in: environment)
        case .secondary:
            return SoftAccentFillStyle(opacity: InlineButtonFill.softAccentOpacity(isDark: isDark)).resolve(in: environment)
        case .destructive:
            return AccessibleColors.destructiveButtonFill.color
        case .destructiveSecondary:
            return AccessibleColors.destructiveButtonFill.color.opacity(InlineButtonFill.softDestructiveOpacity(isDark: isDark))
        }
    }
}

/// 按鈕上的字色。次要按鈕在有主機主題時跟主題的 tint。
private struct InlineButtonTextStyle: ShapeStyle {
    let kind: InlineButtonKind

    func resolve(in environment: EnvironmentValues) -> Color {
        switch kind {
        case .primary:
            return OnProminentFillStyle().resolve(in: environment)
        case .secondary:
            return environment.hostThemeTint ?? AccessibleColors.secondaryButtonText.color
        case .destructive:
            return AccessibleColors.onDestructiveButtonFill.color
        case .destructiveSecondary:
            return AccessibleColors.destructiveButtonSoftText.color
        }
    }
}

/// 頁內按鈕樣式:膠囊形、實色(內容區不用 Liquid Glass)。停用時中性淡底加次要文字色,進行中的轉圈與改字由呼叫端放進 label。
struct InlineButtonStyle: ButtonStyle {
    var kind: InlineButtonKind
    var size: InlineButtonSize

    func makeBody(configuration: Configuration) -> some View {
        InlineButtonBody(configuration: configuration, kind: kind, size: size)
    }
}

private struct InlineButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: InlineButtonKind
    let size: InlineButtonSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let textStyle: AnyShapeStyle = isEnabled ? AnyShapeStyle(InlineButtonTextStyle(kind: kind)) : AnyShapeStyle(Color.secondaryText)
        let fillStyle: AnyShapeStyle = isEnabled ? AnyShapeStyle(InlineButtonFillStyle(kind: kind)) : AnyShapeStyle(DisabledProminentFill.color(in: colorScheme))
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(textStyle)
            .padding(.horizontal, size.horizontalPadding)
            .frame(minWidth: size.minWidth, minHeight: size.height)
            .background(fillStyle, in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension View {
    /// 頁內按鈕:`kind` 決定顏色,`size` 決定標準(50pt)或小型(34pt)。
    func inlineButton(_ kind: InlineButtonKind, size: InlineButtonSize = .standard) -> some View {
        buttonStyle(InlineButtonStyle(kind: kind, size: size))
    }

    /// 主要按鈕(主色實心);一頁最多一顆。
    func primaryInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.primary, size: size) }

    /// 次要按鈕(主色淡底)。
    func secondaryInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.secondary, size: size) }

    /// 破壞性按鈕(紅色實心),用在確認後真的會刪東西的動作。
    func destructiveInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.destructive, size: size) }

    /// 破壞性次要按鈕(紅色淡底),用在警告性質的次要動作(例如登出)。
    func destructiveSecondaryInlineButton(size: InlineButtonSize = .standard) -> some View { inlineButton(.destructiveSecondary, size: size) }
}
