import SwiftUI

extension View {
    /// 泡泡外的區塊與卡片底(#1560):色票 `surface-raised`;裡面的文字按鈕改用 `accent-text`
    /// (主色綠在這個底上不到 4.5:1)。`bordered` 給「區塊裡再一塊同色區」或玻璃卡片上的列,靠邊線分辨。
    /// `surface` 只給放在 grouped 清單裡的卡片改用清單列底(#1563,`guideCard`)。
    func raisedSurface<S: InsettableShape>(
        in shape: S, bordered: Bool = false, surface: PaletteToken = .surfaceRaised
    ) -> some View {
        tint(.palette(.accentText))
            .background(.palette(surface), in: shape)
            .overlay { if bordered { shape.strokeBorder(.palette(.separator)).allowsHitTesting(false) } }
    }

    func raisedSurface(
        cornerRadius: CGFloat, bordered: Bool = false, surface: PaletteToken = .surfaceRaised
    ) -> some View {
        raisedSurface(in: RoundedRectangle(cornerRadius: cornerRadius), bordered: bordered, surface: surface)
    }
}
