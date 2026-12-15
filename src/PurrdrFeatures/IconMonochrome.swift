import SwiftUI

extension View {
    func iconMonochrome() -> some View { tint(Color.primary) }
}

extension Image {
    func iconMonochrome() -> some View { foregroundStyle(Color.primary) }
}

struct MonochromeIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon.tint(Color.primary)
        }
    }
}

extension LabelStyle where Self == MonochromeIconLabelStyle {
    static var monochromeIcon: MonochromeIconLabelStyle { MonochromeIconLabelStyle() }
}
