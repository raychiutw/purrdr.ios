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
    /// 控制層的實心按鈕(右上 ✓／＋、輸入框送出與停止):`brandSolid` 底加白色符號(兩種模式都白)。
    /// 停用時沿用中性停用外觀(`DisabledProminentButtonStyle`)。
    func brandSolidButtonStyle() -> some View {
        modifier(BrandSolidButtonModifier())
    }
}

struct BrandSolidButtonModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if !isEnabled {
            content.buttonStyle(DisabledProminentButtonStyle())
        } else {
            content.buttonStyle(.borderedProminent).tint(.brandSolid).foregroundStyle(.white)
        }
    }
}
