import SwiftUI

/// 引導與指令區塊的間距與外框(#1563,DESIGN「新增主機引導」)。
enum GuideMetrics {
    /// 卡片內距。
    static let cardPadding: CGFloat = 16
    static let cardCornerRadius: CGFloat = 18
    /// 相鄰卡片之間。
    static let cardSpacing: CGFloat = 16
}

extension View {
    /// 引導、指令與說明的卡片(#1563):一般是 `surface-raised`;放在 grouped 清單裡的(安裝 sheet)以
    /// `guideCardSurface` 改用清單列底——`surface-raised` 與 grouped 頁面底同值。裡面的文字按鈕與連結用 `accent-text`。
    func guideCard() -> some View { modifier(GuideCardModifier()) }

    /// 卡片或清單列裡的指令框(#1563):底與外面同色階,深色時靠邊線分辨。
    func commandBox() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        return padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.palette(.surfaceRaised), in: shape)
            .overlay { shape.strokeBorder(.palette(.separator)).allowsHitTesting(false) }
    }
}

private struct GuideCardModifier: ViewModifier {
    @Environment(\.guideCardSurface) private var surface

    func body(content: Content) -> some View {
        content
            .padding(GuideMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tint(.palette(.accentText))
            .background(.palette(surface), in: .rect(cornerRadius: GuideMetrics.cardCornerRadius))
    }
}

private struct GuideCardSurfaceKey: EnvironmentKey {
    static let defaultValue = PaletteToken.surfaceRaised
}

extension EnvironmentValues {
    /// 引導卡片的底。
    var guideCardSurface: PaletteToken {
        get { self[GuideCardSurfaceKey.self] }
        set { self[GuideCardSurfaceKey.self] = newValue }
    }
}

/// 步驟清單的編號圓點:`accent` 底配 `on-accent` 字,大小跟字級。
struct StepNumber: View {
    let number: Int
    @ScaledMetric(relativeTo: .footnote) private var size = 26.0

    var body: some View {
        Text(verbatim: "\(number)")
            .font(.footnote.bold())
            .foregroundStyle(.palette(.onAccent))
            .frame(width: size, height: size)
            .background(.palette(.accent), in: .circle)
            .accessibilityHidden(true)
    }
}
