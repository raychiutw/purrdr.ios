import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension Color {
    static var iconInk: Color {
        #if canImport(UIKit)
        Color(uiColor: .label)
        #else
        Color.primary
        #endif
    }
}

extension View {
    func iconMonochrome() -> some View { tint(Color.iconInk) }
}

/// 清單內 Label 的圖示一律 `ListIconTint`(#1376、#1562),文字不變;破壞性動作另有紅色的 label style。
/// 綠色只是預設:Label 自己指定了顏色(狀態、警告、錯誤)時,在那個 Label 加 `.keepsIconColor()`,圖示保留它的顏色。
struct BrandIconLabelStyle: LabelStyle {
    @Environment(\.keepsLabelIconColor) private var keepsOwnColor

    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            if keepsOwnColor {
                configuration.icon
            } else {
                configuration.icon.foregroundStyle(ListIconTint())
            }
        }
    }
}

private struct KeepsLabelIconColorKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 這個 Label 自己指定了顏色,`BrandIconLabelStyle` 不要蓋成品牌綠。
    var keepsLabelIconColor: Bool {
        get { self[KeepsLabelIconColorKey.self] }
        set { self[KeepsLabelIconColorKey.self] = newValue }
    }
}

extension View {
    /// 接在自己指定顏色的 `Label` 之後(通常緊跟 `.foregroundStyle(...)`),讓清單的圖示色不蓋掉語意色。
    func keepsIconColor() -> some View { environment(\.keepsLabelIconColor, true) }
}

extension LabelStyle where Self == BrandIconLabelStyle {
    static var brandIcon: BrandIconLabelStyle { BrandIconLabelStyle() }
}

extension View {
    /// 空狀態(`ContentUnavailableView`)維持系統灰:清單的 `.brandIcon` 不染到它的圖示。
    /// 所有 `ContentUnavailableView` 都要接它(`BrandSolidUsageTests.emptyStatesStaySystemGray` 掃描)。
    func emptyStateLabels() -> some View { labelStyle(.automatic) }
}
