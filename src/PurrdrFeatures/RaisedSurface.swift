import SwiftUI

extension View {
    /// 泡泡外的區塊與卡片底(#1560):色票 `surface-raised`;裡面的文字按鈕改用 `accent-text`
    /// (主色綠在這個底上不到 4.5:1)。`bordered` 給「區塊裡再一塊同色區」或玻璃卡片上的列,靠邊線分辨。
    func raisedSurface<S: InsettableShape>(in shape: S, bordered: Bool = false) -> some View {
        tint(.palette(.accentText))
            .background(.palette(.surfaceRaised), in: shape)
            .overlay { if bordered { shape.strokeBorder(.palette(.separator)).allowsHitTesting(false) } }
    }

    func raisedSurface(cornerRadius: CGFloat, bordered: Bool = false) -> some View {
        raisedSurface(in: RoundedRectangle(cornerRadius: cornerRadius), bordered: bordered)
    }
}

extension View {
    /// 展開箭頭是互動提示,一律 `accent-text`(#1560)。系統 `DisclosureGroup` 的箭頭跟著前景色、不跟 tint,
    /// 所以套用的地方 label 與內容要各自指定前景色。
    func accentDisclosureIndicator() -> some View {
        foregroundStyle(.palette(.accentText))
    }
}
