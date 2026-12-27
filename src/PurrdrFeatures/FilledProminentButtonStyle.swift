import PurrdrCore
import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension View {
    /// 頁內實心按鈕的系統膠囊:填色與字色由呼叫端給(主色走 `accent`,破壞性走紅色)。
    func solidCapsuleButton(fill: AnyShapeStyle, onFill: AnyShapeStyle) -> some View {
        buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(fill).foregroundStyle(onFill)
    }

    /// 控制層填色底的主要按鈕(`.borderedProminent`):底是色票 `accent`、字是 `on-accent`。
    /// 內容區改用 `primaryInlineButton()`(`InlineButtonGuardTests`)。
    func filledProminentButtonStyle() -> some View {
        modifier(FilledProminentModifier())
    }
}

/// prominent 樣式的字預設是白色,改用色票 `on-accent`(淺色黑、深色白,#1557)。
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

/// 停用的填色按鈕(#812):`disabled-fill` 底加 `ink-secondary` 字、膠囊形;深淺色、增加對比都看得清字,不跟系統停用外觀變黑。
struct DisabledProminentButtonStyle: ButtonStyle {
    /// 最小高度;頁內按鈕用它對齊啟用時的尺寸。
    var minHeight: CGFloat = 0
    /// 啟用時撐滿寬度的按鈕給 `.infinity`,停用時才不會縮小;`nil` 是跟著字寬。
    var maxWidth: CGFloat?

    /// 用到停用外觀的填色按鈕都是膠囊(SwiftUI 讀不到 `buttonBorderShape`);圓形的用 `NeutralDisabledCircleButtonStyle`。
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.palette(.inkSecondary))
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: maxWidth, minHeight: minHeight)
            .disabledControl(Capsule())
    }
}

/// 系統 tint(ADR-0011):控制項、文字、勾勾與圖示這些細的東西,色票 `accent-tint`(= `accent-text`,淺色深綠)。
/// 大面積填色不吃它,用 `AccentFillStyle`。
struct AccentTintStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        PaletteColor.accentText.color
    }
}

extension Color {
    init(_ color: ThemeColor) {
        self.init(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255)
    }
}
