import PurrdrDesign
import SwiftUI

extension View {
    /// 控制層的實心按鈕(右上 ✓／＋、輸入框送出與停止):色票的 `accent` 底加 `on-accent` 符號(淺色黑、深色白)。
    /// 停用時沿用中性停用外觀(`DisabledProminentButtonStyle`)。
    /// `isCircle`:圓形鈕(工具列 ＋)停用時也保持圓形,不變成有內距的膠囊。
    func brandSolidButtonStyle(isCircle: Bool = false) -> some View {
        modifier(BrandSolidButtonModifier(isCircle: isCircle))
    }
}

extension View {
    /// `brandSolidButtonStyle` 按鈕的 **label** 要套這個:系統工具列與 prominent 樣式會蓋掉按鈕外層的
    /// `foregroundStyle`,只寫在外層時符號仍是白色(#1557 模擬器實測)。
    func brandSolidLabel() -> some View {
        modifier(BrandSolidLabelModifier())
    }
}

struct BrandSolidLabelModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if isEnabled {
            content.foregroundStyle(.palette(.onAccent))
        } else {
            content
        }
    }
}

struct BrandSolidButtonModifier: ViewModifier {
    let isCircle: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if !isEnabled {
            if isCircle {
                content.buttonStyle(NeutralDisabledCircleButtonStyle())
            } else {
                content.buttonStyle(DisabledProminentButtonStyle())
            }
        } else {
            content.buttonStyle(.borderedProminent).tint(.palette(.accent)).foregroundStyle(.palette(.onAccent))
        }
    }
}

/// 圓形實心鈕(送出、工具列 ＋)停用時的中性外觀:`disabled-fill` 圓底加 `ink-secondary` 符號。
struct NeutralDisabledCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.palette(.inkSecondary))
            .padding(7)
            .disabledControl(Circle())
    }
}
