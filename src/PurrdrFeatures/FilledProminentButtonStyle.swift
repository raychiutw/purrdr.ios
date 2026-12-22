import PurrdrCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension View {
    /// 頁內實心按鈕的系統膠囊:填色與字色由呼叫端給(主色走 `prominentFill`,破壞性走紅色)。
    func solidCapsuleButton(fill: AnyShapeStyle, onFill: AnyShapeStyle) -> some View {
        buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(fill).foregroundStyle(onFill)
    }

    /// 控制層填色底的主要按鈕(`.borderedProminent`):底是色票 `accent`、字是 `on-accent`。
    /// 內容區改用 `primaryInlineButton()`(`InlineButtonGuardTests`)。
    func filledProminentButtonStyle() -> some View {
        modifier(FilledProminentModifier())
    }
}

/// prominent 樣式的字預設是白色,改用 `onProminentFill`(色票 `on-accent`:淺色黑、深色白,#1557)。
/// 停用時改用自畫的中性外觀(#726、#812):系統 prominent 的停用外觀在深色玻璃上會變黑底、字看不見,
/// 所以停用是 `ink-secondary` 字加 `disabled-fill` 底(`DisabledProminentButtonStyle`)。
private struct FilledProminentModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if !isEnabled {
            content.buttonStyle(DisabledProminentButtonStyle())
        } else {
            content.buttonStyle(.borderedProminent).tint(.palette(.accent)).foregroundStyle(.palette(.onAccent))
        }
    }
}

extension View {
    /// 停用與中性控制的填色(#1561):底加 `separator` 邊線。`disabled-fill` 與清單列底、淺色增加對比的頁面底、
    /// 深色玻璃同值或幾乎同值,只靠填色分不出形狀(`ControlFillTests`)。
    func controlFill<S: InsettableShape>(_ token: PaletteToken, in shape: S) -> some View {
        background(.palette(token), in: shape)
            .overlay { shape.strokeBorder(.palette(ControlFill.border)).allowsHitTesting(false) }
    }
}

/// `controlFill` 的邊線 token。
enum ControlFill {
    static let border = PaletteToken.separator
}

/// 停用的填色按鈕(#812):`disabled-fill` 底加 `ink-secondary` 字、膠囊形;深淺色、增加對比都看得清字,不跟系統停用外觀變黑。
struct DisabledProminentButtonStyle: ButtonStyle {
    /// 最小高度;頁內按鈕用它對齊啟用時的尺寸。
    var minHeight: CGFloat = 0

    /// 用到停用外觀的填色按鈕都是膠囊(SwiftUI 讀不到 `buttonBorderShape`);圓形的用 `NeutralDisabledCircleButtonStyle`。
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.palette(.inkSecondary))
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: minHeight)
            .controlFill(.disabledFill, in: Capsule())
    }
}

/// 主色 tint(ADR-0011):給控制項與文字著色,**不是填色**。四種外觀的值等於 Asset Catalog `AccentColor`
/// (淺色、深色是 App 綠;增加對比是較深／較亮的高對比值),用色票的 `accent` 與 `accent-text` 組出來。
struct AccentTintStyle: ShapeStyle {
    static func token(isDark: Bool, highContrast: Bool) -> PaletteToken {
        isDark || highContrast ? .accentText : .accent
    }

    func resolve(in environment: EnvironmentValues) -> Color {
        Self.token(isDark: environment.colorScheme == .dark, highContrast: environment.colorSchemeContrast == .increased).color
    }
}

extension Color {
    init(_ color: ThemeColor) {
        self.init(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255)
    }
}
