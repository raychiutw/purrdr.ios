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

struct MonochromeIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon.foregroundStyle(Color.iconInk)
        }
    }
}

extension LabelStyle where Self == MonochromeIconLabelStyle {
    static var monochromeIcon: MonochromeIconLabelStyle { MonochromeIconLabelStyle() }
}
