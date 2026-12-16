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

/// 清單內 Label 的圖示一律 `brandSolid`(#1376),文字不變;破壞性動作另有紅色的 label style。
struct BrandIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon.foregroundStyle(Color.brandSolid)
        }
    }
}

extension LabelStyle where Self == BrandIconLabelStyle {
    static var brandIcon: BrandIconLabelStyle { BrandIconLabelStyle() }
}
