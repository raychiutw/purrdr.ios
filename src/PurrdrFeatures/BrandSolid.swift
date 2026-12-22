import PurrdrCore
import SwiftUI

extension Color {
    /// 圖示與實心按鈕的固定品牌綠(#1376):取自 `BrandColor.dark`,淺色與深色模式都用它、不隨外觀變。
    /// 不是 AccentColor(tint、連結、選取照舊隨外觀)。
    static var brandSolid: Color { Color(BrandColor.dark) }
}

/// `Color.brandSolid` 的 ShapeStyle 寫法(`.tint(.brandSolid)`、`.fill(.brandSolid)`)。
struct BrandSolidStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color { .brandSolid }
}

extension ShapeStyle where Self == BrandSolidStyle {
    static var brandSolid: BrandSolidStyle { BrandSolidStyle() }
}

extension View {
    /// 控制層的實心按鈕(右上 ✓／＋、輸入框送出與停止):`brandSolid` 底加 `on-accent` 符號(淺色黑、深色白)。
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
            content.buttonStyle(.borderedProminent).tint(.brandSolid).foregroundStyle(.palette(.onAccent))
        }
    }
}

/// 圓形實心鈕停用時的中性外觀:淡灰圓底加次要色符號(與送出鈕停用一致)。
struct NeutralDisabledCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.secondaryText)
            .padding(7)
            .background(.fill.tertiary, in: Circle())
    }
}
