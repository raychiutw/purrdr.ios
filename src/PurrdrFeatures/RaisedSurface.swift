import SwiftUI

extension View {
    /// 泡泡外的區塊與卡片底(#1560):色票 `surface-raised`;裡面的文字按鈕改用 `accent-text`
    /// (主色綠在這個底上不到 4.5:1)。`bordered` 給「區塊裡再一塊同色區」或玻璃卡片上的列,靠邊線分辨。
    func raisedSurface<S: InsettableShape>(in shape: S, bordered: Bool = false) -> some View {
        cardBackground(.surfaceRaised, in: shape, bordered: bordered)
    }

    func raisedSurface(cornerRadius: CGFloat, bordered: Bool = false) -> some View {
        raisedSurface(in: RoundedRectangle(cornerRadius: cornerRadius), bordered: bordered)
    }

    /// 同一個卡片底,但底色與邊線由外面的容器決定(#1563,`CardSurface`)。
    func containerCardSurface(cornerRadius: CGFloat) -> some View {
        modifier(ContainerCardSurfaceModifier(cornerRadius: cornerRadius))
    }

    fileprivate func cardBackground<S: InsettableShape>(_ fill: PaletteToken, in shape: S, bordered: Bool) -> some View {
        tint(.palette(.accentText))
            .background(.palette(fill), in: shape)
            .overlay { if bordered { shape.strokeBorder(.palette(.separator)).allowsHitTesting(false) } }
    }
}

private struct ContainerCardSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.cardSurface) private var surface

    func body(content: Content) -> some View {
        content.cardBackground(surface.fill, in: RoundedRectangle(cornerRadius: cornerRadius), bordered: surface.bordered)
    }
}

/// 引導卡片的底與邊線(#1563):由外面的容器決定,呼叫端不選。和清單列底同一套:
/// `appGroupedList()`／`appSheetList()`／`floatingGlass(in:)` 設定,沒有容器時是 `surface-raised`。
struct CardSurface: Equatable, Sendable {
    var fill: PaletteToken
    var bordered: Bool

    static let page = CardSurface(fill: .surfaceRaised, bordered: false)
    /// grouped 頁面底和 `surface-raised` 同值,所以和清單列底同色。
    static let groupedList = CardSurface(fill: .surfaceList, bordered: false)
    static let sheetList = CardSurface(fill: .surfaceField, bordered: false)
    /// 玻璃上算不出底色:和選項列一樣加邊線(#1560)。
    static let glass = CardSurface(fill: .surfaceRaised, bordered: true)
}

extension EnvironmentValues {
    @Entry var cardSurface = CardSurface.page
}
